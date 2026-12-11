# 1. 과제 개요 및 구현 환경

이번 과제에서는 7주차까지 실습한 내용(VM, 네트워크·방화벽, 로드밸런서, Redis, 모니터링, 보안)과 9주차 Terraform을 묶어서, 가상의 야구단 "단국 베어스"의 시즌권 예매 서비스 **스트라이크**를 Solid Cloud에 직접 구축했다. 단순히 서버를 띄우는 데서 끝내지 않고, 우선순위를 정한 뒤 그에 맞는 구조를 고르고, 부하·장애·보안 시나리오로 정말 그 목표를 지키는지 수치로 확인하는 것을 목표로 했다.

- 우선순위는 **성능·확장(1순위)**, **가용성(2순위)** 이다. 중복 예매 0건은 순위와 별개로 반드시 지킬 조건으로 두었다.
- 시나리오는 **S1(웹 서버 장애)** 와 **S4(보안 사고, 시크릿 유출)** 를 골랐다.
- 인프라는 Terraform으로 한 번에 만들고 지울 수 있게 했고, 저장소는 https://github.com/bdbboi/strike-infra 에 공개했다.

| 항목 | 설정 |
|---|---|
| 클라우드 | Solid Cloud (Apache CloudStack), Zone DKU |
| 네트워크 | Shared Network 10.0.13.0/24, OpenVPN으로 접속 |
| VM | 4대 (lb 1, web 2, data 1), Small 오퍼링, Ubuntu 24.04, 디스크 20GB |
| IaC | Terraform 1.x + cloudstack/cloudstack provider ~> 0.5.0 |
| 초기 설정 | cloud-init (SSH 키 등록, 비밀번호 로그인 비활성화, 역할별 패키지) |
| 애플리케이션 | Python 3 Flask + Redis (systemd 서비스) |
| 프록시 | Nginx (upstream, proxy_cache, proxy_next_upstream) |
| 테스트 도구 | ab(Apache Bench), curl, gitleaks, Trivy |
| 작업 환경 | Windows PC, VS Code 터미널(PowerShell), Git |
| 시각 기준 | VM 로그는 UTC, 로컬 PC 기록은 KST (본문에 따로 표시) |

# 2. 서비스 정의와 요구사항

## 2.1 어떤 서비스인가

스트라이크는 단국 베어스 홈경기 시즌권을 예매하는 웹 서비스다. 사용자는 홈경기 목록을 보고, 경기별로 남은 좌석 수를 확인한 다음 좌석을 예매한다. 실제 결제나 개인정보는 다루지 않고 좌석 수와 예매 결과만 테스트 데이터로 처리했다.

시즌권 예매를 고른 이유는 트래픽 모양이 뚜렷하기 때문이다. 평소에는 거의 요청이 없다가 예매 오픈 시각에 사람이 한꺼번에 몰린다. 이 순간에 느려지면 사용자가 새로고침을 반복해서 부하가 더 커지고, 서버가 죽거나 같은 좌석이 두 번 팔리면 바로 민원이 된다. 그래서 수업에서 배운 로드밸런싱, 캐시, 장애 대응을 다 써볼 수 있는 주제라고 생각했다.

## 2.2 우선순위

| 순위 | 속성 | 이유 |
|---|---|---|
| 1 | 성능·확장 | 오픈 직후 10분에 요청이 몰린다. 응답이 느려지면 새로고침이 늘어나 부하가 더 커지는 악순환이 생긴다. |
| 2 | 가용성 | 오픈 시간대에 서버 한 대가 죽어도 사용자는 에러를 보면 안 된다. |
| 3 | 보안 | 결제를 다루지 않으므로 API 키, DB 비밀번호 같은 운영 시크릿 관리에 집중한다. |
| 4 | 비용 | 수업용 VM 할당 범위 안에서 4대로 제한한다. |

정합성(같은 좌석 중복 판매 0건)은 우선순위 표에 넣지 않고 "무조건 지켜야 하는 조건"으로 따로 두었다. 성능을 위해 정합성을 포기하는 선택지는 처음부터 없다고 본 것이다.

## 2.3 기능 요구사항과 API

| 메서드 | 경로 | 설명 | 캐시 |
|---|---|---|---|
| GET | /health | 처리한 서버 이름 반환 (분산 확인용) | 없음 |
| GET | /games | 홈경기 10경기 목록 | Nginx 10초 |
| GET | /seats?game=N | N번 경기 잔여 좌석 | Nginx 3초 |
| POST | /reserve?game=N | 좌석 1석 예매, 매진이면 409 | 없음 (쓰기) |

경기당 좌석은 테스트를 위해 200석으로 줄였다. /games에는 DB 조회를 흉내 내려고 50ms 지연을 일부러 넣었는데, 캐시 효과를 확인하기 위해서였다.

## 2.4 규모 산정

| 항목 | 가정 | 계산 |
|---|---|---|
| 시즌권 수량 | 5,000장 | - |
| 오픈 시 접속 사용자 | 30,000명 (수량의 6배) | - |
| 사용자당 요청 수 | 10회 (목록, 좌석 조회 반복, 예매) | 300,000 요청 |
| 몰리는 시간 | 오픈 후 10분 | 평균 500 RPS |
| 피크 | 평균의 약 4배 | 약 2,000 RPS |
| 읽기:쓰기 비율 | 9:1 | 피크 읽기 1,800 / 쓰기 200 RPS |

수량의 6배라는 접속자 수는 인기 경기 예매 때 "몇 배수 경쟁" 같은 표현을 생각해서 잡은 가정이다. 정확한 근거는 없지만, 이 숫자를 기준으로 구조와 테스트 목표를 정했다. 읽기가 압도적으로 많기 때문에 조회는 캐시로 흡수하고, 쓰기(예매)는 Redis의 원자적 연산으로 처리하는 방향을 잡았다.

## 2.5 SLO와 에러버짓

| 지표 | 목표 |
|---|---|
| 조회 API p95 응답 시간 | 300ms 이하 |
| 예매 API p95 응답 시간 | 1초 이하 |
| 에러율(5xx) | 1% 이하 |
| 중복 예매 | 0건 |
| 월 가용성 | 99.9% |
| 웹 서버 1대 장애 시 | 사용자 에러 최소화, 30초 이내 정상 분산 |
| RPO / RTO | 15분 / 30분 |

13주차 이론의 에러버짓 계산을 이 서비스에 대입해 보면 다음과 같다.

| 계산 | 식 | 결과 |
|---|---|---|
| 30일 허용 중단 시간 | 30 × 24 × 60 × (1 − 0.999) | 43.2분 |
| 오픈 1회(30만 요청)당 허용 실패 | 300,000 × 0.001 | 300건 |
| 에러율 1%일 때 번레이트 | 1% ÷ 0.1% | 10 (30일 예산을 3일에 소진) |

평균 대신 p95를 목표로 둔 이유는, 예매 오픈 때 대부분은 빠르더라도 일부 사용자가 몇 초씩 기다리면 그 사람들이 새로고침을 연타하기 때문이다. 평균은 이런 꼬리 지연을 가려 버린다.

# 3. 아키텍처 설계

## 3.1 전체 구성

![전체 아키텍처](img/arch.png){width=100%}

| VM | 역할 | 주요 구성 | 열린 포트 |
|---|---|---|---|
| strike-lb | 진입점 | Nginx 리버스 프록시, upstream 2대, proxy_cache, ab | 22, 80, 443 |
| strike-web1 | 앱 서버 | Flask 앱(systemd), Restart=always | 22, 5000 |
| strike-web2 | 앱 서버 | web1과 동일 | 22, 5000 |
| strike-data | 데이터 | Redis 6379, requirepass, 15분 RDB 백업 | 22, 6379(web만) |

VM은 모두 Small 오퍼링, Ubuntu 24.04, 루트 디스크 20GB이고 Terraform 한 번으로 4대가 같이 만들어진다. IP는 Shared Network에서 자동으로 받으며, 보고서에서는 IP 끝자리를 가리거나 역할 이름으로 적었다.

## 3.2 설계 포인트

- **읽기 부하는 Nginx 캐시로 흡수**: /games는 10초, /seats는 3초 캐시한다. 좌석 수가 3초 늦게 보여도 예매는 Redis에서 다시 확인하므로 정합성에는 문제가 없다. 백엔드가 죽었을 때는 proxy_cache_use_stale로 오래된 캐시라도 보여준다.
- **쓰기는 Redis DECR 한 번으로 처리**: 잔여 좌석을 DECR하고 결과가 0보다 작으면 다시 INCR한 뒤 매진(409)을 돌려준다. 앱 서버가 2대라도 Redis 명령은 하나씩 순서대로 실행되기 때문에 중복 판매가 생기지 않는다.
- **웹 서버 장애는 Nginx가 자동으로 우회**: max_fails=2, fail_timeout=5s로 실패한 서버를 5초 동안 빼고, proxy_next_upstream으로 실패한 요청을 다른 서버로 다시 보낸다.
- **시크릿은 코드 밖으로**: Redis 비밀번호는 각 web VM의 /etc/strike/app.env(권한 600)에만 있고, 앱은 환경변수로 읽는다.

## 3.3 단일 장애점(SPOF)

| 구성 요소 | SPOF 여부 | 영향 | 이번 과제에서의 대응 | 상용화 시 개선 |
|---|---|---|---|---|
| web1/web2 | 아님 | 1대 장애 시 나머지가 처리 | Nginx 헬스 판정 + 재시도 (S1에서 검증) | 오토스케일링 |
| strike-lb | **SPOF** | 죽으면 서비스 전체 중단 | Terraform으로 빠르게 재생성 | keepalived VIP 또는 관리형 LB |
| strike-data | **SPOF** | 예매 불가, 조회는 캐시로 일부 유지 | 15분 RDB 백업 + 복구 절차 검증 | Redis Sentinel 또는 관리형 Redis |

lb와 data가 SPOF로 남은 건 알고 있었다. 4주차 실습에서 keepalived를 해봤지만, VM을 4대로 줄이면서 이번에는 웹 계층 이중화와 시나리오 검증에 집중하는 쪽을 택했다.

## 3.4 대안 비교

| 결정 | 선택 | 대안 | 선택 이유 |
|---|---|---|---|
| 좌석 저장소 | Redis | MySQL/PostgreSQL | 좌석 차감이 단순 카운터라서 DECR 한 번이면 된다. RDB를 쓰면 행 잠금과 트랜잭션 설계가 필요해서 이틀 안에 하기엔 부담이 컸다. 영속성은 RDB 스냅샷으로 보완했다. |
| 로드밸런서 | Nginx (VM) | HAProxy, CloudStack LB 규칙 | 실습에서 계속 쓴 도구라 익숙했고, LB와 캐시를 한 프로세스에서 같이 처리할 수 있다. |
| 캐시 위치 | Nginx proxy_cache | 앱 내부 캐시, Redis 캐시 | 요청이 앱까지 가지 않고 lb에서 끝나므로 효과가 가장 크다. |
| 실행 방식 | systemd 서비스 | Docker, Kubernetes | 4대 규모에서는 systemd가 단순하다. K8s는 이론 위주로 다뤘고 클러스터를 따로 만들 여유가 없었다(12.3절). |
| 네트워크 | Shared Network | Isolated Network + 포트포워딩 | Isolated가 더 안전하지만 시간 부족으로 Shared를 쓰고, 대신 호스트 ufw로 포트를 막았다. |
| VM 수 | 4대 | 6대 이상(lb·data 이중화) | 할당량과 시간 안에서 시나리오(S1, S4)를 끝까지 검증하는 쪽을 택했다. |

# 4. 워크플로우

## 4.1 요청 흐름

1. 사용자가 VPN을 통해 strike-lb의 80번 포트로 요청한다.
2. /games, /seats 요청은 Nginx 캐시에 있으면 바로 응답한다(X-Cache-Status: HIT).
3. 캐시에 없거나 /reserve 같은 쓰기 요청이면 upstream의 web1 또는 web2로 넘긴다.
4. Flask 앱이 Redis(strike-data)에 비밀번호로 인증하고 조회 또는 DECR을 수행한다.
5. web 하나가 응답하지 않으면 Nginx가 다른 web으로 재시도하고, 실패한 서버는 5초간 빠진다.

## 4.2 배포 흐름

![배포 워크플로우](img/deploy.png){width=100%}

CI 파이프라인(GitHub Actions)은 만들지 못했고, 위 단계를 로컬 VS Code 터미널에서 순서대로 실행했다.

## 4.3 시나리오 대응 흐름

14주차 이론의 장애 대응 흐름(감지 → 선언 → 완화 → 복구 → 재발 방지)을 두 시나리오에 맞춰 적용했다.

| 단계 | S1 웹 서버 장애 | S4 시크릿 유출 |
|---|---|---|
| 감지 | 클라이언트 응답 코드, Nginx error.log | gitleaks 스캔 결과 |
| 선언 | (개인 과제라 생략, 실제라면 온콜 호출) | 유출 사고로 선언, 키 담당자 호출 |
| 완화 | Nginx가 실패 서버 제외 + 다른 서버로 재시도 (자동) | 키 폐기·재발급, 코드에서 제거 |
| 복구 | web1 서비스 재시작 → 자동 재분산 | 환경변수로 주입, 재스캔 |
| 재발 방지 | 설정값 조정, 모니터링·알림 추가 계획 | pre-commit 훅, CI 스캔 계획 |

# 5. Terraform 구성과 재현성

## 5.1 파일 구성

| 파일 | 내용 |
|---|---|
| provider.tf | cloudstack/cloudstack ~> 0.5.0, Terraform 1.0 이상 |
| variables.tf | api_url, api_key·secret_key(sensitive), name_prefix, shared_network_id, web_count, ssh_public_key |
| data.tf | Zone DKU, Ubuntu_24.04 템플릿, Small/Medium 오퍼링을 이름으로 조회 |
| main.tf | locals.vms 맵 + for_each로 VM 4대 생성, 역할별 패키지 지정 |
| templates/cloud-init.tftpl | 비밀번호 로그인 끄기, SSH 공개키 등록, 패키지 설치, /etc/dku-lab-role 기록 |
| outputs.tf | 역할별 IP 맵 출력 |
| terraform.tfvars.example | 가짜 값이 든 예시 파일. 실제 terraform.tfvars는 .gitignore로 제외 |

## 5.2 VM 생성 코드 (main.tf)

VM을 리소스 4개로 따로 쓰지 않고 `locals`의 맵과 `for_each`로 만들었다. 역할을 하나 추가하려면 맵에 한 줄만 넣으면 된다. 템플릿이나 오퍼링 ID를 하드코딩하지 않고 data source에서 이름으로 찾아오기 때문에, 다른 계정에서도 tfvars만 바꾸면 그대로 돌아간다.

```
locals {
  vms = {
    lb   = { role = "lb",   packages = ["nginx", "curl", "apache2-utils"] }
    web1 = { role = "web",  packages = ["python3-flask", "python3-redis", "curl"] }
    web2 = { role = "web",  packages = ["python3-flask", "python3-redis", "curl"] }
    data = { role = "data", packages = ["redis-server", "curl"] }
  }
}

resource "cloudstack_instance" "vm" {
  for_each         = local.vms
  name             = "strike-${each.key}-${var.name_prefix}"
  service_offering = data.cloudstack_service_offering.small.id
  network_id       = var.shared_network_id
  template         = data.cloudstack_template.ubuntu.id
  zone             = data.cloudstack_zone.dku.name
  root_disk_size   = 20
  expunge          = true
  user_data = templatefile("${path.module}/templates/cloud-init.tftpl", {
    role           = each.value.role
    packages       = each.value.packages
    ssh_public_key = var.ssh_public_key
  })
}
```

- `name`에 학번(name_prefix)을 붙여서 같은 Zone을 쓰는 다른 학생의 VM과 이름이 겹치지 않게 했다.
- `expunge = true`를 넣어서 destroy 할 때 VM이 휴지통 상태로 남지 않고 바로 지워지게 했다. 이게 없으면 다시 apply 할 때 이름 충돌이 날 수 있다.
- `user_data`에 역할별로 다른 cloud-init을 넣는다. 같은 템플릿에서 packages만 다르게 들어간다.

## 5.3 초기 설정 (cloud-init)

```yaml
#cloud-config
ssh_pwauth: false
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    lock_passwd: true
    ssh_authorized_keys:
      - ${ssh_public_key}
package_update: true
packages:
%{ for p in packages ~}
  - ${p}
%{ endfor ~}
write_files:
  - path: /etc/dku-lab-role
    content: |
      ${role}
```

처음에는 Terraform 변수로 VM 비밀번호를 넣는 방식이었는데, 변수의 default 값이 저장소에 올라갈 수 있다는 걸 깨닫고 방식을 바꿨다. 지금은 `ssh_pwauth: false`와 `lock_passwd: true`로 비밀번호 로그인을 완전히 막고 SSH 공개키만 등록한다. `/etc/dku-lab-role` 파일은 VM에 들어갔을 때 이 VM이 무슨 역할인지 바로 확인하려고 넣었다.

## 5.4 변수와 시크릿 처리

api_key, secret_key는 `sensitive = true`로 지정해 plan/apply 출력에 값이 안 찍히게 했고, 실제 값은 .gitignore로 제외한 terraform.tfvars에만 넣었다. .gitignore에는 `.terraform/`, `*.tfstate`, `*.tfvars`(단, `!*.tfvars.example`), `.env`, 키 파일을 넣었다. tfstate에도 리소스 속성이 평문으로 들어가기 때문에 tfvars만큼 조심해야 한다.

## 5.5 재현성 검증

| 작업 | 결과 | 소요 시간 |
|---|---|---|
| 첫 terraform apply (VM 4대) | 성공 | 약 1분 7초 |
| terraform destroy | 4대 삭제 (expunge=true) | 22.2초 |
| 다시 terraform apply | 4대 재생성 | 67.8초 |
| cloud-init 완료 대기 | 패키지 설치 포함 | 약 3분 이상 (정확히 재지 못함) |
| deploy.ps1 실행 | Redis·앱·Nginx 설정 완료 | 55.6초 |
| web2만 `-replace`로 교체 | 키 로그인 성공, role=web, passwordauthentication no | - |

destroy 후 다시 만들어도 같은 구성이 나오는 것은 확인했다. 전체 재구축 시간은 apply + cloud-init + deploy를 합쳐 약 6~7분으로 RTO 목표 30분 안에 들어온다. 다만 재생성하면 IP가 바뀌는 문제가 있었다(5.7절).

## 5.6 정적 분석

| 도구 | 대상 | 결과 |
|---|---|---|
| terraform validate | terraform/ | Success |
| gitleaks | strike-infra 저장소 전체 이력 | no leaks found |
| Trivy config | terraform/ | 오설정 0건 |

Trivy는 0건이 나왔지만 그대로 믿기는 어렵다. 체크 번들 다운로드가 실패해서 내장 규칙으로만 돌았고, CloudStack용 규칙이 거의 없다. "문제가 없다"기보다는 "검사할 수 있는 범위가 좁았다"에 가깝다. 실제로 web의 5000번 포트가 열려 있는 문제(11장)는 Trivy로 잡히지 않았다.

## 5.7 진행 중 겪은 문제

| 문제 | 원인 | 해결 |
|---|---|---|
| plan이 "No changes"와 변수 미선언 에러를 냄 | VS Code에서 .tf 파일을 저장하지 않음 (크기 0) | 저장 후 다시 plan |
| 기본 비밀번호가 저장소에 올라갈 뻔함 | variables.tf에 default로 비밀번호를 둠 | 변수 삭제, SSH 키 방식으로 변경 |
| sensitive 지정 후 plan에 user_data 4건 변경 표시 | 템플릿 입력값 표시 방식이 바뀜 (값 자체는 동일) | 실제 변경이 아니라 apply 안 함 |
| 재생성 후 lb의 80번이 막혀 curl 타임아웃 | IP가 바뀌었는데 스크립트의 옛 IP로 실행 → data용 ufw가 lb에 적용됨 | IP 수정, lb에 80/443 허용, 잘못 들어간 6379 규칙 삭제 |
| 배포 스크립트 첫 실행 실패 | cloud-init이 끝나기 전에 설정 시작 | `cloud-init status --wait` 확인 후 재실행 |

가장 크게 배운 건 네 번째 문제였다. 명령어 자체는 틀리지 않았는데, 대상 IP가 바뀌었다는 사실 하나 때문에 엉뚱한 VM의 방화벽이 바뀌었다. 다음에는 `terraform output -json`에서 IP를 읽어오도록 스크립트를 바꾸는 게 맞다.

# 6. 애플리케이션과 서버 설정

## 6.1 예매 로직 (app.py)

```python
@app.route("/reserve", methods=["POST"])
def reserve():
    gid = request.args.get("game", "1")
    left = r.decr(f"seats:{gid}")  # 원자적 감소 → 중복 판매 방지
    if left < 0:
        r.incr(f"seats:{gid}")
        return jsonify(ok=False, reason="sold out", host=HOST), 409
    return jsonify(ok=True, left=left, host=HOST)
```

처음 생각한 방식은 "GET으로 남은 좌석을 읽고, 0보다 크면 SET으로 1 줄인다"였는데, 이렇게 하면 두 요청이 동시에 같은 값을 읽고 둘 다 예매에 성공하는 경쟁 상태가 생긴다. DECR은 읽기와 감소를 Redis 안에서 한 번에 처리하기 때문에 이 문제가 없다. 0 밑으로 내려간 경우는 다시 INCR로 되돌리고 409를 준다. 매진 직후에는 잠깐 -1이 되는 순간이 있지만, 그 요청은 실패로 처리되고 바로 복구되므로 실제로 팔린 좌석 수에는 영향이 없다.

Redis 비밀번호는 `os.environ["REDIS_PASSWORD"]`로 읽는다. `.get()`이 아니라 `[]`를 쓴 건, 환경변수가 없으면 기본값으로 조용히 넘어가지 않고 시작할 때 바로 에러가 나게 하려고 그런 것이다.

## 6.2 Nginx 설정

```
upstream strike_app {
    server <WEB1_IP>:5000 max_fails=2 fail_timeout=5s;
    server <WEB2_IP>:5000 max_fails=2 fail_timeout=5s;
}
location /games {
    proxy_pass http://strike_app;
    proxy_cache strike;
    proxy_cache_valid 200 10s;
    proxy_cache_use_stale error timeout http_500 http_502 http_503;
    add_header X-Cache-Status $upstream_cache_status;
}
location / {
    proxy_pass http://strike_app;
    proxy_next_upstream error timeout http_502 http_503;
}
```

각 설정값을 이렇게 정한 이유는 아래와 같다.

| 설정 | 값 | 이유 |
|---|---|---|
| max_fails | 2 | 1이면 일시적인 실패 한 번에도 서버를 빼 버린다. 2번 연속 실패하면 진짜 문제로 본다. |
| fail_timeout | 5s | 기본값 10초는 죽은 서버를 너무 늦게 다시 확인한다. 반대로 서버가 살아났을 때도 5초면 다시 분산된다. |
| proxy_next_upstream | error timeout 502 503 | 연결 실패나 게이트웨이 에러면 다른 서버로 재시도한다. POST는 Nginx가 기본으로 재시도하지 않는다. |
| /games 캐시 | 10s | 경기 목록은 거의 바뀌지 않는다. |
| /seats 캐시 | 3s | 좌석 수는 계속 바뀌므로 짧게. 정확한 값은 예매 시 Redis가 판단한다. |
| proxy_cache_use_stale | error timeout 5xx | 백엔드가 다 죽어도 마지막 목록은 보여준다. |

## 6.3 서비스 실행과 배포 스크립트

앱은 systemd 서비스로 돌렸다. `EnvironmentFile`로 /etc/strike/app.env(권한 600)의 비밀번호를 환경변수로 넘기고, `Restart=always`로 프로세스가 죽으면 자동으로 다시 띄운다.

배포는 PC에서 실행하는 deploy.ps1 하나로 했다. Redis 비밀번호를 Read-Host로 입력받은 뒤 data(Redis 설정·ufw) → web1, web2(앱·서비스·app.env) → lb(Nginx 설정·reload) 순서로 ssh/scp 설정을 하고, 마지막에 /health로 확인한다. 전체 설정이 55.6초 만에 끝났지만, 스크립트 맨 위에 IP가 하드코딩돼 있는 한계가 있다(5.7절).

# 7. 성능 측정

## 7.1 측정 방법

- ab(Apache Bench)를 strike-lb VM 안에서 실행했다. VPN 구간의 영향을 빼고 서버 쪽 성능만 보려고 그렇게 했는데, 대신 네트워크 구간이 빠진 수치라는 점을 감안하고 봐야 한다.
- 캐시 효과는 같은 요청을 두 번 보내 X-Cache-Status 헤더가 MISS에서 HIT로 바뀌는지로 확인했다.
- 분산은 /health 응답의 host 값이 web1, web2로 번갈아 나오는지로 확인했다.
- 테스트 명령은 저장소의 tests/load_test.sh에 정리했다.

## 7.2 부하 테스트 결과

| 대상 | 요청 수 / 동시성 | 처리량 | 평균 | p95 | 실패 |
|---|---|---|---|---|---|
| GET /games (캐시 HIT) | 5,000 / 50 | 17,422.70 RPS | 2.870ms | 3ms | 0 |
| GET /health (캐시 없음, 2대 분산) | 3,000 / 50 | 2,381.76 RPS | 20.993ms | 26ms | 0 |
| POST /reserve (경기 2, 200석) | 300 / 30 | 1,874.79 RPS | - | 19ms | 아래 설명 |

![엔드포인트별 처리량과 p95 응답 시간](img/ab_result.png){width=100%}

테스트 동안 lb의 access.log에는 총 8,317줄이 쌓였다.

## 7.3 캐시 효과 분석

같은 lb, 같은 동시성(50)에서 캐시를 타는 /games가 캐시를 안 타는 /health보다 약 7.3배(17,422 ÷ 2,381) 많은 요청을 처리했다. /games는 원래 앱에서 50ms를 일부러 기다리는 엔드포인트인데도 p95가 3ms였다는 건, 요청이 web까지 가지 않고 lb에서 끝났다는 뜻이다.

반대로 /health는 매번 web까지 가야 해서 p95가 26ms였다. 결국 이 구조에서 성능을 좌우하는 건 "캐시에 얼마나 많이 맞느냐"이고, 그래서 읽기가 90%인 이 서비스에서 캐시를 lb에 둔 선택이 가장 효과가 컸다.

## 7.4 중복 예매 검증

![동시 예매 300건 결과](img/reserve_result.png){width=80%}

/reserve는 200석인 경기에 300건을 동시 30개로 보내서 일부러 매진 상황을 만들었다. 결과는 성공 200건, 매진(409) 100건이었고 테스트 후 잔여 좌석은 정확히 0이었다. 즉 동시 요청이 몰려도 팔린 좌석 수가 정확히 200이었고 중복 판매는 0건이었다.

ab가 결과에 "Failed requests: 200"이라고 표시했는데, 이건 실패가 아니다. ab는 첫 응답의 본문 길이를 기준으로 길이가 다르면 Length 실패로 센다. 성공 응답은 `left` 값(199, 198, ...)의 자릿수가 계속 바뀌고 매진 응답은 내용이 달라서 길이가 달라진 것이다. 실제 HTTP 에러는 Non-2xx로 따로 나오는데, 그 100건이 정확히 매진 409였다.

## 7.5 SLO 대조

| 지표 | 목표 | 측정 | 판정 |
|---|---|---|---|
| 조회 p95 | 300ms 이하 | 캐시 HIT 3ms, 캐시 없음 26ms | 달성 |
| 예매 p95 | 1초 이하 | 19ms | 달성 |
| 에러율 | 1% 이하 | 부하 테스트 5xx 0건, S1 개선 후 0% | 달성 |
| 중복 예매 | 0건 | 0건 (200석 → 잔여 0, 409 100건) | 달성 |
| 피크 처리량 | 약 2,000 RPS | 캐시 경로 17,422 RPS, 캐시 없는 경로 2,381 RPS | 테스트 환경 기준 달성 |
| 웹 1대 장애 시 에러 | 최소화 | 516건 중 에러 0건 | 달성 |
| RPO | 15분 | cron 15분 백업 설정 | 설정 완료 (자동 실행은 미확인) |
| RTO | 30분 | Redis 복구 약 21초, 전체 재구축 약 6~7분 | 달성 |
| 월 가용성 | 99.9% | 장기 측정 못함 | 측정 불가 |

부하 테스트가 lb 안에서 돌았고 요청 수도 실제 산정치(30만 건)보다 훨씬 적기 때문에, "목표를 충족했다"기보다는 "이 구성으로 목표 근처까지 갈 수 있다는 근거를 얻었다" 정도로 보는 게 맞다고 생각한다.

## 7.6 용량 계획

측정값을 2.4절의 피크 부하에 대입해서, 지금 구성으로 버틸 수 있는지 계산해 봤다.

| 항목 | 계산 | 결과 |
|---|---|---|
| 피크 쓰기 부하 | 2,000 × 10% | 200 RPS |
| 예매 처리 여유 | 1,874 ÷ 200 | 약 9.4배 |
| /games 캐시 미스 | 10초에 1번 | 0.1 RPS |
| /seats 캐시 미스 | 10경기 × (1 ÷ 3초) | 약 3.3 RPS |
| web까지 가는 요청 | 200 + 0.1 + 3.3 | 약 204 RPS |
| web 1대가 죽었을 때 | 남은 1대가 약 204 RPS 처리 | /health 기준 1대당 약 1,190 RPS 처리 가능 |

캐시 덕분에 피크 2,000 RPS 중 web까지 가는 건 약 204 RPS뿐이라서, web 1대가 죽어도 남은 1대로 버틸 수 있다는 계산이 나온다. 다만 /health는 Redis를 안 쓰는 가벼운 요청이라 1대당 1,190 RPS는 좋게 잡은 값이다. 또 Flask 내장 서버로 돌렸기 때문에 실제 운영이라면 gunicorn 같은 WSGI 서버로 바꿔야 한다. 이 계산에서 진짜 병목은 web이 아니라 lb 1대(모든 요청이 지나감)와 Redis 1대(모든 쓰기가 지나감)다.

# 8. 시나리오 S1: 웹 서버 장애

## 8.1 상황과 목표

예매 오픈 시간대에 웹 서버 한 대(web1)의 앱 프로세스가 죽는 상황을 가정했다. 목표는 사용자가 에러를 거의 보지 않고(에러율 1% 이하), 서버가 살아나면 30초 안에 다시 분산이 되는 것이다.

## 8.2 실험 방법

- lb에서 /health를 반복 요청하는 루프를 돌리고, 요청마다 시각과 응답 코드를 로그로 남겼다. 로그를 보면 초당 8~9건 정도가 나갔다.
- 루프가 도는 중에 web1에서 `sudo systemctl stop strike`로 앱을 멈추고, 약 20초 뒤 다시 start했다.
- 같은 실험을 두 번 했다. 먼저 현재 설정(개선 후)으로 하고, 그 다음 일부러 설정을 약하게 만든 상태(개선 전: max_fails 없음, proxy_next_upstream off)로 해서 비교했다. 실험 후 설정은 원래대로 되돌렸다.
- 로그는 저장소의 scenarios/s1_after.log, s1_before.log에 있다. 시각은 VM 기준 UTC다.

![S1 장애 시 요청 흐름](img/s1.png){width=85%}

## 8.3 타임라인 (개선 후 설정)

| 시각(UTC) | 구분 | 이벤트 | 근거 |
|---|---|---|---|
| 19:27:02 | 준비 | 요청 루프 시작, web1/web2 번갈아 응답 | s1_after.log |
| 19:27:18 | 주입 | web1 strike 서비스 중지 | 터미널 기록 |
| 19:27:18 | 완화 | 실패 요청을 Nginx가 web2로 재시도해 200 응답, web1은 5초간 제외 | s1_after.log, error.log |
| 19:27:18 ~ 19:27:40 | 영향 | 모든 요청을 web2가 처리, 에러 0건 | s1_after.log |
| 19:27:40 | 복구 | web1 서비스 재시작 | 터미널 기록 |
| 19:27:40 이후 | 복구 | fail_timeout 지난 뒤 web1이 다시 분산에 포함 | /health 응답 |
| 19:28:01 | 종료 | 요청 루프 종료 | s1_after.log |

## 8.4 로그 분석과 전후 비교

![S1 초당 요청과 응답 코드 (위: 개선 전, 아래: 개선 후)](img/s1_timeline.png){width=100%}

| 항목 | 개선 전 (재시도 off) | 개선 후 (현재 설정) |
|---|---|---|
| 장애 구간 | 19:33:58 ~ 19:34:17 (19초) | 19:27:18 ~ 19:27:40 (22초) |
| 총 요청 | 525건 | 516건 |
| 200 응답 | 523건 | 516건 |
| 502 응답 | 2건 (19:33:58, 19:34:09) | 0건 |
| 에러율 | 0.38% | 0% |
| 사용자 체감 중단 | 에러 2번 | 없음 |

개선 전에도 에러율은 1% 아래였지만, 에러가 난 시점이 흥미로웠다. 첫 502는 장애 직후 첫 요청이고, 두 번째 502는 약 11초 뒤였다. Nginx 기본값이 max_fails=1, fail_timeout=10s라서 10초가 지나자 죽은 web1에 한 번 더 요청을 보내본 것이고, 재시도가 꺼져 있으니 그 실패가 그대로 사용자에게 502로 나간 것이다. 장애가 더 길었다면 10초마다 한 번씩 502가 계속 났을 것이다. 개선 후에는 같은 상황에서 실패한 요청을 web2로 다시 보내서 사용자는 에러를 보지 않았다.

에러버짓으로 환산해 보면, 오픈 1회당 허용 실패가 300건(2.5절)인데 개선 전 구성은 20초 장애에 2건을 썼다. 장애가 10분 이어졌다면 약 60건(10초마다 1건)으로 예산의 20%를 쓰는 셈이다. 개선 후 구성은 0건이다.

## 8.5 포스트모템

| 항목 | 내용 |
|---|---|
| 요약 | web1 앱 중지 22초 동안 사용자 에러 0건 (개선 전 구성은 2건) |
| 원인 | 앱 프로세스 중지 (실험으로 유발). 실제라면 앱 크래시, 메모리 부족, 배포 실수 |
| 탐지 | 클라이언트 응답 코드와 Nginx error.log의 connect() failed. 자동 알림 없음 |
| 영향 | 개선 후 없음. 개선 전 502 2건 (0.38%) |
| 잘한 점 | upstream 재시도와 실패 서버 제외 설정만으로 사용자 에러를 0으로 만듦 |
| 아쉬운 점 | 탐지를 사람이 로그를 보고 함. POST /reserve는 비멱등이라 Nginx가 재시도하지 않음 → 예매 도중 서버가 죽으면 에러 가능 |
| 재발 방지 | 5xx 비율·upstream 다운 알림 추가, 예매 요청에 멱등 키를 두고 안전하게 재시도, lb 이중화 |

이 포스트모템은 누가 잘못했는지가 아니라 "구조가 어떻게 실패를 흡수했는지"에 초점을 맞춰 썼다. 14주차에서 배운 비난 없는 포스트모템 방식이다.

# 9. 시나리오 S4: 보안 사고 (시크릿 유출)

## 9.1 상황과 목표

개발자가 백업 스크립트에 AWS 액세스 키를 하드코딩한 채 커밋하는 상황을 가정했다. 공개 저장소에 올라가면 자동화된 봇이 키를 수집해 악용할 수 있다. 목표는 세 가지다.

1. 이미 커밋된 시크릿을 탐지한다.
2. 코드에서 시크릿을 빼고 환경변수로 주입한다.
3. 같은 실수가 다시 커밋되는 것 자체를 막는다.

실제 키를 쓰면 안 되기 때문에 7주차 자료에 나온 더미 형식의 AWS 키를 썼고, 제출 저장소(strike-infra)와 분리된 연습용 로컬 저장소(s4-demo)에서 진행했다. 이 연습 저장소는 공개하지 않았다.

## 9.2 타임라인

시각은 로컬 PC 기준(KST)이며 터미널 기록을 보고 적은 근사치다.

| 시각(KST) | 구분 | 이벤트 |
|---|---|---|
| 04:45경 | 사고 | s4-demo에 더미 AWS 키가 하드코딩된 backup.py 커밋 |
| 04:46경 | 감지 | `gitleaks detect` 실행 → aws-access-token 1건 탐지 (1커밋 스캔) |
| 04:47경 | 완화 | 키를 환경변수(os.environ)에서 읽도록 수정 후 커밋 |
| 04:48경 | 확인 | 재스캔: 2커밋 스캔, 여전히 leaks found: 1 → git 이력에 남아 있음 |
| 04:50경 | 재발 방지 | .git/hooks/pre-commit에 gitleaks 훅 설치, 키를 넣고 커밋 시도 → 차단 |
| 04:52경 | 확인 | 제출 저장소 strike-infra 전체 이력 스캔 → no leaks found |

## 9.3 전후 비교

| 항목 | 대응 전 | 대응 후 |
|---|---|---|
| 하드코딩된 키 커밋 | 그대로 커밋됨 | pre-commit 훅이 커밋 자체를 차단 |
| 코드 내 키 | backup.py에 평문 | 환경변수로 주입 |
| 이력 스캔 결과 | leaks found: 1 | 코드 수정만으로는 여전히 1 (이력 정리 필요) |
| 제출 저장소 | - | 전체 이력 no leaks found |

pre-commit 훅은 커밋 직전에 gitleaks를 돌리고, 시크릿이 있으면 0이 아닌 종료 코드를 돌려줘서 커밋을 막는 짧은 스크립트다. 커밋을 시도했을 때 "secret detected, commit blocked" 메시지와 함께 커밋이 만들어지지 않는 것을 확인했다.

## 9.4 실제 서비스에 적용한 것

연습 저장소와 별개로, 제출한 스트라이크 인프라에는 다음을 적용했다.

- Redis 비밀번호는 코드와 저장소에 없고, 각 web VM의 /etc/strike/app.env(권한 600)에만 있다. 배포 스크립트도 비밀번호를 Read-Host로 입력받아서 파일에 남기지 않는다.
- terraform.tfvars, tfstate, .terraform/, 키 파일, .env는 .gitignore로 제외했고, api_key/secret_key 변수는 sensitive로 지정했다.
- VM 기본 비밀번호 변수를 아예 없애고 SSH 키 로그인만 허용했다.
- Redis 6379 포트는 data VM의 ufw로 web1, web2에서만 허용했다. lb에서 접속하면 막히고 web1에서는 열리는 것을 확인했다.

## 9.5 포스트모템

| 항목 | 내용 |
|---|---|
| 요약 | 하드코딩된 클라우드 키가 커밋됨. 탐지 후 환경변수로 전환, pre-commit 훅으로 재발 차단 |
| 원인 | 개발 편의를 위해 키를 코드에 직접 넣음. 커밋 전에 검사하는 장치가 없었음 |
| 영향(가정) | 공개 저장소였다면 키 탈취 → 클라우드 리소스 무단 사용, 요금 폭탄, 백업 데이터 유출 |
| 가장 중요한 교훈 | 코드에서 지워도 git 이력에 남는다. **키 폐기·재발급이 먼저**이고, 필요하면 git filter-repo로 이력 정리 |
| 이번에 생략한 것 | 더미 키라 폐기 절차와 이력 정리는 하지 않음 |
| 재발 방지 | pre-commit 훅(로컬) + CI에서도 gitleaks 실행 (훅은 `--no-verify`로 우회 가능하므로) |
| 재현 못한 부분 | 탈취된 키로 비정상 외부 통신이 생기는 단계(이상 egress 탐지) |

# 10. 백업과 복구 (RPO / RTO)

## 10.1 백업 방식

data VM에 /etc/cron.d/strike-backup을 만들어 15분마다 Redis SAVE를 실행하고 dump.rdb를 /var/backups/strike/dump-HHMM.rdb로 복사한다. 15분 주기라서 최악의 경우 15분치 예매 데이터를 잃을 수 있고, 이것이 RPO 15분의 근거다. 이 cron 파일에는 Redis 비밀번호가 들어 있어서 저장소에는 올리지 않았다.

## 10.2 복구 테스트

| 시각(UTC) | 이벤트 |
|---|---|
| 20:46:46 | SAVE 후 백업 복사 (dump-2046.rdb, 215B). 이때 경기 5 잔여 좌석은 195 |
| 직후 | `DEL seats:5`로 데이터 손실 유발 → 조회 시 nil |
| 20:47:40 | 복구 시작: redis 중지, 백업 파일을 dump.rdb로 덮어쓰기, redis 시작 |
| 20:48:01 | 복구 완료: seats:5 = 195 확인, lb를 거친 /seats 조회도 left 195 |

| 지표 | 목표 | 측정 | 비고 |
|---|---|---|---|
| RPO | 15분 | 15분 (백업 주기) | 마지막 백업 이후 데이터는 잃음 |
| RTO (Redis 데이터만) | 30분 | 약 21초 | 20:47:40 → 20:48:01 |
| RTO (VM 전체 소실) | 30분 | 약 6~7분 (추정) | apply + cloud-init + 배포 + 복원 |

## 10.3 한계

14주차 이론의 3-2-1 원칙(복사본 3개, 매체 2종류, 1개는 다른 장소)과 비교하면 지금 백업은 부족하다. 백업 파일이 data VM 안에만 있어서 VM이 통째로 사라지면 백업도 같이 사라진다. 실제로는 오브젝트 스토리지 같은 다른 위치에 복사해야 한다. cron이 실제로 15분마다 도는지도 첫 실행까지 확인하지는 못했다.

# 11. 보안

## 11.1 적용한 보안 조치

| 영역 | 적용 내용 | 확인 방법 |
|---|---|---|
| 접속 | SSH 키 인증만 허용, 비밀번호 로그인 비활성화, 기본 비밀번호 변수 제거 | sshd 설정에서 passwordauthentication no |
| 네트워크 | data ufw: 22 + 6379(web 2대만). lb ufw: 22, 80, 443 | lb에서 6379 접속 차단, web1에서 PONG |
| 시크릿 | Redis 비밀번호 app.env(600), 배포 시 입력, tfvars/tfstate gitignore, sensitive 변수 | gitleaks no leaks found |
| 데이터 | Redis requirepass, 테스트용 가짜 데이터만 사용 | - |
| IaC | Trivy config, terraform validate | 오설정 0건 (규칙 범위 한계) |
| 보고서 | IP 끝자리, 비밀번호, 계정 정보 가림 | - |

## 11.2 위협 분석

자산(좌석 데이터, Redis 비밀번호, 클라우드 API 키, VM 접근 권한)별로 위협과 대응을 정리했다.

| 위협 | 대상 | 현재 대응 | 남은 위험 |
|---|---|---|---|
| 클라우드 키 유출 | API 키 | gitignore, sensitive, gitleaks, pre-commit | CI 검사 없음 |
| SSH 무차별 대입 | VM | 비밀번호 로그인 차단, 키 인증만 | fail2ban 없음 |
| Redis 무단 접근 | 좌석 데이터 | requirepass + ufw로 web만 허용 | Redis 통신 암호화 없음 |
| lb 우회 직접 접근 | web 앱 | 없음 | **web 5000번이 Shared Network에 열려 있음** |
| 통신 도청 | 요청/응답 | VPN 구간만 암호화 | **TLS 없음** |
| 매크로 예매 | 좌석 | 없음 | 1인당 제한, 봇 차단 없음 |
| 대량 요청(DoS) | lb | 캐시로 일부 흡수 | 요청 속도 제한 없음 |
| 비밀번호 노출 | Redis 비밀번호 | Read-Host 입력 | 배포 중 ssh 명령줄 인자로 전달됨 (잠깐 프로세스 목록에 보일 수 있음) |

## 11.3 남은 위험과 개선 계획

- web VM에 ufw를 걸어 5000번을 lb IP에서만 받도록 해야 한다. 지금은 lb를 거치지 않고 web에 직접 붙을 수 있다.
- TLS를 적용해야 한다. 지금은 VPN 안에서만 쓰니까 괜찮지만 외부 공개라면 필수다.
- 배포 스크립트에서 비밀번호를 명령줄로 넘기는 대신, scp로 파일을 보내고 바로 권한을 바꾸는 방식이 더 안전하다.
- Nginx `limit_req`로 IP당 요청 속도를 제한하면 매크로와 대량 요청을 어느 정도 막을 수 있다.

# 12. 비용과 상용화

## 12.1 비용 추정

Solid Cloud는 학교 자원이라 비용이 들지 않아서, 같은 구성을 AWS 서울 리전에 올린다고 가정하고 계산했다. Small 오퍼링과 비슷한 t3.small(2 vCPU, 2GB)을 기준으로 했다.

| 항목 | 단가 | 수량 | 월 비용 |
|---|---|---|---|
| EC2 t3.small (ap-northeast-2, 온디맨드) | 시간당 $0.0260 (월 약 $18.98) | 4대 | 약 $75.9 |
| EBS, 데이터 전송 | - | - | 계산에서 제외 |

시즌권 5,000명 기준으로 나누면 1인당 월 약 $0.015다. 다만 이 서비스는 1년에 며칠만 트래픽이 몰리기 때문에, 상시 4대를 켜두기보다 평소엔 최소 구성으로 두고 예매 오픈 전에만 web을 늘리는 방식이 훨씬 싸다.

## 12.2 이중화 비용과 가용성

14주차 계산 방식으로 lb를 2대로 이중화했을 때를 비교해 봤다. lb 장애 시 중단 시간은 가정값이다.

| 항목 | lb 1대 (현재) | lb 2대 (keepalived) |
|---|---|---|
| 월 비용 | $75.9 | $94.9 (+$18.98) |
| lb 장애 시 중단 (가정) | 재생성 약 7분 | VIP 전환 약 3초 |
| 에러버짓(43.2분) 소진율 | 7 ÷ 43.2 = 약 16.2% | 0.05 ÷ 43.2 = 약 0.1% |

월 약 $19(25%)를 더 내면 lb 장애 한 번에 에러버짓의 16%를 쓰던 것이 거의 0이 된다. 예매 오픈 시간대의 장애는 바로 민원으로 이어지기 때문에, 상용화한다면 lb 이중화는 충분히 가치가 있다고 판단했다.

## 12.3 Kubernetes로 옮긴다면

11~13주차 내용으로 보면 web VM + systemd는 Deployment(replicas 2)로, Restart=always와 Nginx 헬스 판정은 liveness/readinessProbe로, app.env는 Secret으로, deploy.ps1은 Helm 차트로 바꿀 수 있다. 여기에 HPA를 붙이면 오픈 시간 부하에 맞춰 web을 자동으로 늘릴 수 있다. 다만 HPA는 지표를 보고 반응하는 방식이라 늘어나는 데 시간이 걸리므로, 시각이 정해진 예매 오픈에는 미리 replicas를 늘려두는 예약 확장을 같이 쓰는 게 맞다고 생각한다.

## 12.4 상용화하려면

- lb와 data의 SPOF 제거: 관리형 로드밸런서, 관리형 Redis 다중 AZ
- 오픈 시각에 맞춘 예약 스케일아웃 + 대기열(가상 대기실)로 폭주 제어
- HTTPS, WAF, 봇 차단(매크로 예매 방지), 1인당 예매 수 제한
- 실제 결제 연동 시 결제 실패·취소와 좌석 반환 처리, 감사 로그
- Prometheus/Grafana 모니터링과 번레이트 기반 알림
- CI/CD에 terraform plan, gitleaks, Trivy를 넣어 리뷰 전에 자동 검사

# 13. AI 활용

설계 검토, Terraform 코드와 배포 스크립트 초안, 에러 원인 분석, 보고서 구성 정리에 AI(Claude)를 썼다. API 키나 비밀번호, 실제 tfvars 값은 대화에 입력하지 않았고, 테스트용 비밀번호도 보고서와 저장소에는 넣지 않았다.

AI가 틀렸거나 그대로 따르면 문제가 됐던 경우도 있었다. 자세한 기록은 저장소의 ai-log.md에 있다.

| 상황 | AI의 제안 | 실제 결과와 내가 한 조치 |
|---|---|---|
| S4 더미 키 | 형식이 맞지 않는 더미 키를 만들어줌 | gitleaks가 탐지하지 못함 → 7주차 자료의 더미 키 형식으로 바꿔 재실험 |
| terraform plan 예측 | sensitive 지정 후 "No changes"가 나올 거라고 함 | 실제로는 user_data 4건 in-place 변경이 표시됨. 값이 바뀐 건 아니라 apply하지 않음 |
| 배포 스크립트 | cloud-init 완료와 IP 고정을 전제로 작성 | IP가 바뀌어 lb에 data용 ufw가 걸리고 80번이 막힘 → IP 수정, 규칙 정리, 직접 cloud-init 완료 확인 |
| 연결 테스트 | lb에서 redis-cli로 테스트하라고 함 | lb에는 redis-cli가 없음(exit 127) → bash /dev/tcp로 포트 확인 |

느낀 점은, AI가 써준 명령어가 "어떤 VM에서" 실행되는지, 그리고 환경이 바뀌었을 때(재생성 후 IP 변경)도 맞는지는 내가 직접 확인해야 한다는 것이다. 특히 ufw 사고는 명령어 자체는 맞았는데 대상이 틀려서 생긴 문제였다. 또 AI의 예측("No changes일 것")은 실제 실행 결과로 검증하기 전까지는 가설일 뿐이라는 것도 배웠다.

# 14. 결론 및 회고

Nginx 캐시와 Redis 원자 연산을 조합한 4대 구성으로, 테스트 환경 기준 성능·가용성 목표와 중복 예매 0건을 지킬 수 있었다. 다만 lb와 data가 단일 장애점으로 남았다.

- **성능**: 캐시를 타는 조회는 17,422 RPS, p95 3ms로 캐시 없는 경로보다 약 7.3배 빨랐다. 예매도 p95 19ms였고, 200석에 300건을 동시에 넣어도 정확히 200석만 팔렸다.
- **가용성**: Nginx 설정값 몇 개(max_fails, fail_timeout, proxy_next_upstream)만으로 web 1대 장애 시 사용자 에러가 2건에서 0건이 됐다.
- **보안**: 시크릿은 코드에서 지워도 git 이력에 남는다는 것을 직접 확인했고, pre-commit 훅으로 커밋 단계에서 막을 수 있었다.
- **재현성**: Terraform으로 destroy 22초, apply 68초 만에 같은 인프라를 다시 만들 수 있었다. 하지만 IP처럼 재생성 때 바뀌는 값을 스크립트에 박아두면 재현성이 쉽게 깨진다.

## 14.1 한계

- lb와 data가 단일 장애점으로 남았다.
- Isolated Network와 포트포워딩을 쓰지 않고 Shared Network에 바로 올렸다. web의 5000번 포트도 막지 않았다.
- TLS를 적용하지 않았다.
- 모니터링(Prometheus/Grafana)과 알림을 최종 구성에 넣지 못해서 장애 탐지가 수동이다.
- 부하 테스트를 lb 안에서 돌려 네트워크 구간이 빠졌고, 요청 수도 산정치보다 작다.
- Policy as Code와 CI 파이프라인을 만들지 못했다.
- 백업이 같은 VM에만 저장되고, cron 자동 실행을 끝까지 확인하지 못했다.
- S4의 이상 외부 통신 탐지 단계와 이력 정리(filter-repo)는 하지 않았다.

## 14.2 회고

7주차까지는 실습마다 콘솔에서 VM을 하나씩 만들고 설정했는데, 이번에 Terraform으로 4대를 한 번에 만들고 지웠다가 1분 남짓 만에 똑같이 다시 만드는 걸 보니 IaC를 왜 쓰는지 체감이 됐다. 반대로 IP처럼 재생성 때 바뀌는 값을 스크립트에 박아두면 "재현 가능한 인프라"가 쉽게 깨진다는 것도 ufw 사고로 직접 겪었다.

S1에서 가장 기억에 남는 건 개선 전 실험의 두 번째 502였다. 처음엔 왜 장애 중간에 갑자기 에러가 하나 더 나는지 몰랐는데, 시각 차이가 약 10초인 걸 보고 Nginx의 fail_timeout 기본값 때문이라는 걸 알았다. 설정값 하나가 실제 사용자 에러로 이어진다는 걸 숫자로 확인한 게 이번 과제에서 가장 의미 있었다.

S4에서는 키를 코드에서 지웠는데도 gitleaks가 계속 잡아내는 걸 보고, 유출 대응의 첫 단계는 코드 수정이 아니라 키 폐기라는 걸 확실히 알게 됐다.

시간이 더 있었다면 lb를 keepalived로 이중화하고, Isolated Network로 옮기고, 7주차에 했던 모니터링을 붙여서 장애 탐지까지 자동으로 되게 만들고 싶다. 그리고 12.3절에서 정리한 것처럼 Kubernetes로 옮겨서 HPA로 자동 확장까지 해보고 싶다.

# 부록 A. 저장소 구조

저장소 주소: https://github.com/bdbboi/strike-infra

| 경로 | 내용 |
|---|---|
| README.md | 소개, 구성도, 주요 수치, 실행 방법 |
| docs/ | REPORT.md, REPORT.pdf, 그림 |
| terraform/ | provider.tf, variables.tf, data.tf, main.tf, outputs.tf, templates/cloud-init.tftpl, terraform.tfvars.example |
| app/app.py | Flask 예매 앱 |
| config/ | strike.service(systemd), nginx-strike.conf |
| scripts/deploy.ps1 | Redis·앱·Nginx 배포 스크립트 |
| tests/load_test.sh | 부하 테스트 명령 (ab) |
| scenarios/ | S1 로그(s1_before.log, s1_after.log), S1·S4·백업 기록 |
| evidence/ | 캡처 (IP, 키, 계정 정보는 가림) |
| ai-log.md, THIRD_PARTY.md | AI 활용 기록, 사용한 오픈소스 목록 |

# 부록 B. 재현 방법

1. `git clone https://github.com/bdbboi/strike-infra.git`으로 저장소를 받는다.
2. terraform/terraform.tfvars.example을 terraform.tfvars로 복사하고 API 키, 네트워크 ID, SSH 공개키를 넣는다(저장소에는 올리지 않는다).
3. VPN을 연결한 뒤 terraform 폴더에서 `terraform init`, `terraform plan`, `terraform apply`를 실행한다.
4. `terraform output vm_ips`로 IP를 확인하고 scripts/deploy.ps1의 IP 변수를 맞춘다.
5. 각 VM에서 `cloud-init status --wait`가 done이 될 때까지 기다린다.
6. `scripts/deploy.ps1`을 실행하고 Redis 비밀번호를 입력한다.
7. `curl http://<lb IP>/health`, `/games`로 동작을 확인하고, lb VM에서 `bash tests/load_test.sh`로 부하 테스트를 한다.
8. 정리할 때는 `terraform destroy`를 실행한다.

# 부록 C. 소스코드

전체 소스코드는 GitHub 저장소(https://github.com/bdbboi/strike-infra)에 있다. 핵심 코드는 본문 5.2절(main.tf), 5.3절(cloud-init), 6.1절(예매 로직), 6.2절(Nginx 설정)에 실었다.

# 참고 자료

- 인프라 설계 및 구축 수업 자료 (1~7주차 실습, 9~14주차 이론)
- HashiCorp, Terraform CloudStack Provider 문서
- Nginx 공식 문서: ngx_http_upstream_module, ngx_http_proxy_module
- Redis 공식 문서: Persistence(RDB), DECR
- gitleaks, Trivy 공식 저장소
- Google SRE Book, "Embracing Risk" (13주차 이론 인용)
- AWS EC2 t3.small ap-northeast-2 온디맨드 가격: DoiT 및 Holori 가격 비교 페이지 (2026년 12월 조회)
