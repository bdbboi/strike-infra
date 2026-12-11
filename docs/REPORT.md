---
title: "인프라 설계 및 구축 최종 과제 보고서"
subtitle: "스트라이크 — 단국 베어스 시즌권 예매 서비스"
author: "32224744 최정연"
---

| 항목 | 내용 |
|---|---|
| 과목 | 인프라 설계 및 구축 |
| 학번 / 이름 | 32224744 / 최정연 |
| 서비스 | 스트라이크 (가상 야구단 단국 베어스 시즌권 예매) |
| 우선순위 | 1순위 성능·확장, 2순위 가용성 |
| 시나리오 | S1 서버 장애, S4 보안 사고(시크릿 유출) |
| 환경 | Solid Cloud(CloudStack, Zone DKU) Shared Network, VM 4대 |
| GitHub 저장소 | https://github.com/bdbboi/strike-infra |

# 1. 서비스 개요와 우선순위

## 1.1 어떤 서비스인가

스트라이크는 가상의 프로야구단 "단국 베어스"의 시즌권을 예매하는 웹 서비스다. 사용자는 홈경기 목록(/games)과 경기별 잔여 좌석(/seats)을 조회하고, 좌석을 예매(POST /reserve)한다. 실제 결제나 개인정보는 다루지 않고, 좌석 수와 예매 결과만 테스트 데이터로 처리한다.

시즌권 예매를 고른 이유는 평소 트래픽은 거의 없다가 오픈 시각에 사람이 한꺼번에 몰리는 서비스라서 이번 과목에서 배운 로드밸런싱, 캐시, 장애 대응을 다 써볼 수 있을 것 같았기 때문이다. 예매 오픈 순간에 서버가 죽거나 같은 좌석이 두 번 팔리면 바로 민원이 되기 때문에 우선순위도 자연스럽게 정해졌다.

## 1.2 우선순위와 이유

| 순위 | 속성 | 이유 |
|---|---|---|
| 1 | 성능·확장 | 오픈 직후 10분에 요청이 몰린다. 느려지면 새로고침이 늘어 부하가 더 커지는 악순환이 생긴다. |
| 2 | 가용성 | 오픈 시간대에 서버 한 대가 죽어도 사용자는 에러를 보면 안 된다. |
| 3 | 보안 | 결제를 다루지 않는 대신 API 키, DB 비밀번호 같은 운영 시크릿 관리에 집중했다. |
| 4 | 비용 | 수업용 VM 할당 범위 안에서 4대로 제한했다. |

정합성(같은 좌석 중복 판매 0건)은 우선순위와 별개로 "무조건 지켜야 하는 조건"으로 두었다.

# 2. 요구사항과 규모 산정

## 2.1 기능 요구사항

- 홈경기 10경기의 목록 조회
- 경기별 잔여 좌석 조회 (경기당 200석으로 축소해서 테스트)
- 좌석 예매, 매진 시 409 응답
- 헬스 체크(/health) 응답으로 어느 서버가 처리했는지 확인

## 2.2 규모 산정

| 항목 | 가정 | 계산 |
|---|---|---|
| 시즌권 수량 | 5,000장 | - |
| 오픈 시 동시 접속 사용자 | 30,000명 (수량의 6배) | - |
| 사용자당 요청 수 | 10회 (목록, 좌석 조회 반복, 예매) | 300,000 요청 |
| 몰리는 시간 | 오픈 후 10분 | 평균 500 RPS |
| 피크 | 평균의 약 4배 | 약 2,000 RPS |
| 읽기:쓰기 비율 | 9:1 | 피크 읽기 1,800 / 쓰기 200 RPS |

읽기가 압도적으로 많기 때문에 목록과 좌석 조회는 캐시로 흡수하고, 쓰기(예매)는 Redis의 원자적 연산으로 처리하는 방향을 잡았다.

## 2.3 목표 SLO

| 지표 | 목표 |
|---|---|
| 조회 API p95 응답 시간 | 300ms 이하 |
| 예매 API p95 응답 시간 | 1초 이하 |
| 에러율(5xx) | 1% 이하 |
| 중복 예매 | 0건 |
| 월 가용성 | 99.9% |
| 웹 서버 1대 장애 시 복귀 | 30초 이내 (사용자 에러 최소화) |
| RPO / RTO | 15분 / 30분 |

# 3. 아키텍처

## 3.1 전체 구성

![전체 아키텍처](img/arch.png){width=100%}

| VM | 역할 | 주요 구성 |
|---|---|---|
| strike-lb | 진입점 | Nginx 리버스 프록시, upstream 2대, proxy_cache, ab(부하 테스트) |
| strike-web1 | 앱 서버 | Flask 앱(systemd), 포트 5000 |
| strike-web2 | 앱 서버 | web1과 동일 |
| strike-data | 데이터 | Redis 6379, 비밀번호 인증, ufw로 web 2대만 허용, 15분 RDB 백업 |

VM은 모두 Small 오퍼링, Ubuntu 24.04, 루트 디스크 20GB이고 Terraform 한 번으로 4대가 같이 만들어진다. IP는 Shared Network(10.0.13.0/24)에서 받으며, 보고서에서는 끝자리를 가렸다.

## 3.2 설계 포인트

- **읽기 부하는 Nginx 캐시로 흡수**: /games는 10초, /seats는 3초 동안 캐시한다. 좌석 수는 3초 정도 늦게 보여도 예매 자체는 Redis에서 다시 확인하기 때문에 정합성에는 문제가 없다. 백엔드가 죽었을 때는 proxy_cache_use_stale로 오래된 캐시라도 보여준다.
- **쓰기는 Redis DECR 한 번으로 처리**: 잔여 좌석을 DECR하고 결과가 0보다 작으면 다시 INCR하고 매진(409)을 돌려준다. 앱 서버가 2대여도 Redis 연산이 원자적이라 중복 판매가 생기지 않는다.
- **웹 서버 장애는 Nginx가 자동으로 우회**: max_fails=2, fail_timeout=5s로 실패한 서버를 5초 동안 빼고, proxy_next_upstream으로 실패한 요청을 다른 서버로 재시도한다.
- **시크릿은 코드 밖으로**: Redis 비밀번호는 각 web VM의 /etc/strike/app.env(권한 600)에만 있고, 앱은 환경변수로 읽는다.

## 3.3 단일 장애점(SPOF)

| 구성 요소 | SPOF 여부 | 영향 | 이번 과제에서의 대응 | 상용화 시 개선 |
|---|---|---|---|---|
| web1/web2 | 아님 | 1대 장애 시 나머지가 처리 | Nginx 헬스 판정 + 재시도 (S1에서 검증) | 오토스케일링 |
| strike-lb | **SPOF** | 죽으면 서비스 전체 중단 | 미대응 (Terraform으로 빠르게 재생성) | keepalived VIP 이중화 또는 관리형 LB |
| strike-data | **SPOF** | 예매 불가, 조회는 캐시로 일부 유지 | 15분 RDB 백업 + 복구 절차 검증 | Redis Sentinel 또는 관리형 Redis |

lb와 data가 SPOF로 남은 건 알고 있다. 4주차 실습에서 keepalived를 해봤지만 VM 수를 4대로 줄이면서 이번에는 웹 계층 이중화에 집중했다.

## 3.4 대안 비교

| 결정 | 선택 | 대안 | 선택 이유 |
|---|---|---|---|
| 좌석 저장소 | Redis | MySQL/PostgreSQL | 좌석 차감이 단순 카운터라서 DECR 한 번이면 된다. RDB를 쓰면 행 잠금과 트랜잭션 설계가 필요해서 2일 안에 하기엔 부담이 컸다. 대신 영속성은 RDB 스냅샷으로 보완했다. |
| 로드밸런서 | Nginx (VM) | HAProxy, CloudStack LB 규칙 | 실습에서 계속 쓴 도구라 익숙했고, LB와 캐시를 한 프로세스에서 같이 처리할 수 있다. |
| 캐시 위치 | Nginx proxy_cache | 앱 내부 캐시, Redis 캐시 | 요청이 앱까지 가지 않고 lb에서 끝나므로 효과가 가장 크다(부하 테스트에서 /games 17,000 RPS 이상). |
| 실행 방식 | systemd 서비스 | Docker 컨테이너, K8s | 4대 규모에서는 systemd가 단순하다. K8s는 이론으로만 다뤘고 클러스터를 따로 만들 여유가 없었다. |
| 네트워크 | Shared Network | Isolated Network + 포트포워딩 | Isolated가 더 안전하지만 시간 부족으로 Shared를 쓰고, 대신 호스트 ufw로 포트를 막았다. 한계에 적었다. |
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

| 단계 | 도구 | 하는 일 |
|---|---|---|
| 1 | git + gitleaks | 커밋 전에 시크릿이 들어갔는지 검사 (S4에서 실제로 차단 확인) |
| 2 | terraform fmt / validate | 문법, 형식 확인 |
| 3 | Trivy config | IaC 설정 정적 분석 |
| 4 | terraform plan / apply | VM 4대 생성, cloud-init으로 SSH 키와 패키지 설치 |
| 5 | scripts/deploy.ps1 | Redis 설정·ufw, 앱 파일과 systemd 서비스, Nginx 설정 배포 |
| 6 | curl | /health, /games 스모크 테스트 |

CI 파이프라인(GitHub Actions)은 만들지 못했고 위 단계를 로컬 VS Code 터미널에서 순서대로 실행했다.

## 4.3 시나리오 대응 흐름

두 시나리오 모두 "탐지 → 영향 확인 → 조치 → 복구 확인 → 포스트모템" 순서로 진행했다. S1은 Nginx 에러 로그와 클라이언트 응답 코드로 탐지하고, S4는 gitleaks 스캔 결과와 pre-commit 훅으로 탐지했다. 자세한 내용은 7장과 8장에 있다.

# 5. Terraform 구성과 재현성

## 5.1 파일 구성

| 파일 | 내용 |
|---|---|
| provider.tf | cloudstack/cloudstack ~> 0.5.0, Terraform 1.0 이상 |
| variables.tf | api_url, api_key·secret_key(sensitive), name_prefix, shared_network_id, ssh_public_key |
| data.tf | Zone DKU, Ubuntu_24.04 템플릿, Small/Medium 오퍼링을 이름으로 조회 |
| main.tf | locals.vms 맵 + for_each로 VM 4대 생성, 역할별 패키지 지정 |
| templates/cloud-init.tftpl | 비밀번호 로그인 끄기, SSH 공개키 등록, 패키지 설치, /etc/dku-lab-role 기록 |
| outputs.tf | 역할별 IP 맵 출력 |
| terraform.tfvars | 실제 값. .gitignore로 제외하고 저장소에는 terraform.tfvars.example만 올림 |

VM을 리소스 4개로 따로 쓰지 않고 `locals`의 맵과 `for_each`로 만들었다. 역할을 하나 추가하려면 맵에 한 줄만 넣으면 된다. 템플릿이나 오퍼링 ID를 하드코딩하지 않고 data source로 이름 검색을 해서, 다른 계정에서도 tfvars만 바꾸면 돌아가게 했다.

## 5.2 재현성 검증

| 작업 | 결과 | 소요 시간 |
|---|---|---|
| 첫 terraform apply (VM 4대) | 성공 | 약 1분 7초 |
| terraform destroy | 4대 삭제 (expunge=true) | 22.2초 |
| 다시 terraform apply | 4대 재생성 | 67.8초 |
| cloud-init 완료 대기 | 패키지 설치 포함 | 약 3분 이상 (정확히 재지 못함) |
| deploy.ps1 실행 | Redis·앱·Nginx 설정 완료 | 55.6초 |
| web2만 `-replace`로 교체 | 키 로그인, role=web, passwordauthentication no 확인 | - |

destroy 후 다시 만들어도 같은 구성이 나오는 것은 확인했지만, 재생성 때 IP가 바뀌는 문제가 있었다(아래 5.4). 전체 재구축 시간은 apply + cloud-init + deploy를 합쳐 약 6~7분으로 RTO 목표 30분 안에 들어온다.

## 5.3 정적 분석

| 도구 | 대상 | 결과 |
|---|---|---|
| terraform validate | terraform/ | Success |
| gitleaks | strike-infra 저장소 전체 이력(4커밋) | no leaks found |
| Trivy config | terraform/ | 오설정 0건. 다만 체크 번들 다운로드가 실패해서 내장 규칙으로만 돌았고, CloudStack용 규칙 자체가 거의 없어서 "문제 없음"이라기보다 "검사 범위가 좁음"에 가깝다. |

## 5.4 진행 중 겪은 문제

- VS Code에서 .tf 파일을 저장하지 않은 채 plan을 돌려서 "No changes"와 변수 미선언 에러가 났다. 파일 크기가 0인 걸 보고 저장 문제인 걸 알았다.
- 기본 비밀번호를 variables.tf의 default로 두었다가 저장소에 올라갈 수 있다는 걸 깨닫고 변수 자체를 지웠다. 대신 cloud-init에서 `ssh_pwauth: false`와 SSH 공개키만 쓰도록 바꿨다.
- destroy 후 재생성하자 IP 끝자리가 바뀌었는데, 배포 스크립트의 IP를 고치지 않고 돌려서 data용 ufw 규칙이 lb에 적용됐다. 그 결과 lb의 80번 포트가 막혀 curl이 타임아웃됐다. IP를 고치고 lb에 80/443 허용, 잘못 들어간 6379 규칙 삭제로 해결했다. 다음에는 `terraform output -json`에서 IP를 읽어오도록 스크립트를 바꾸는 게 맞다.

# 6. 측정 결과

## 6.1 부하 테스트

ab(Apache Bench)를 strike-lb VM 안에서 실행했다. 외부 VPN 구간의 네트워크 지연이 빠진 수치라 실제 사용자 체감보다는 좋게 나온다.

| 대상 | 요청 수 / 동시성 | 처리량 | 평균 | p95 | 실패 |
|---|---|---|---|---|---|
| GET /games (캐시 HIT) | 5,000 / 50 | 17,422.70 RPS | 2.870ms | 3ms | 0 |
| GET /health (캐시 없음, web 2대 분산) | 3,000 / 50 | 2,381.76 RPS | 20.993ms | 26ms | 0 |
| POST /reserve (경기 2, 200석) | 300 / 30 | 1,874.79 RPS | - | 19ms | 아래 설명 |

/reserve는 200석에 300건을 보내서 일부러 매진 상황을 만들었다. 결과는 200건 성공, 100건 409(매진)였고 테스트 후 잔여 좌석은 정확히 0이었다. 즉 동시 요청 30개가 몰려도 중복 판매는 0건이었다. ab가 "Failed 200"이라고 표시했는데, 이건 응답 본문 길이가 첫 응답과 다를 때 세는 Length 항목이라 실제 오류가 아니다(성공 응답과 매진 응답의 길이가 다름).

캐시 동작은 같은 /games를 두 번 요청했을 때 X-Cache-Status가 MISS에서 HIT으로 바뀌는 것으로 확인했다. /health는 응답에 처리한 호스트 이름이 들어 있어서 web1, web2가 번갈아 나오는 것으로 분산을 확인했다. 테스트 동안 lb의 access.log는 총 8,317줄이 쌓였다.

## 6.2 SLO 대조

| 지표 | 목표 | 측정 | 판정 |
|---|---|---|---|
| 조회 p95 | 300ms 이하 | 캐시 HIT 3ms, 캐시 MISS(/health) 26ms | 달성 |
| 예매 p95 | 1초 이하 | 19ms | 달성 |
| 에러율 | 1% 이하 | 부하 테스트 5xx 0건 / S1 개선 후 0% | 달성 |
| 중복 예매 | 0건 | 0건 (200석 → 잔여 0, 409 100건) | 달성 |
| 피크 처리량 | 약 2,000 RPS | 읽기 캐시 17,422 RPS, 캐시 없는 경로 2,381 RPS | 테스트 환경 기준 달성 |
| 웹 1대 장애 시 에러 | 최소화 | 516건 중 에러 0건 | 달성 |
| RPO | 15분 | cron 15분 백업 설정 | 설정 완료 (첫 자동 실행은 미확인) |
| RTO | 30분 | Redis 복구 약 21초, 전체 재구축 약 6~7분 | 달성 |
| 월 가용성 | 99.9% | 장기 측정 못함 | 측정 불가 |

부하 테스트가 lb 안에서 돈 것이고 요청 수도 실제 산정치(30만 건)보다 훨씬 적어서, "목표를 충족했다"기보다는 "이 구성으로 목표 근처까지는 갈 수 있다는 근거를 얻었다" 정도로 보는 게 맞다고 생각한다.

# 7. 시나리오 S1: 웹 서버 장애

## 7.1 상황과 목표

예매 오픈 시간대에 웹 서버 한 대(web1)의 앱 프로세스가 죽는 상황을 가정했다. 목표는 사용자가 에러를 거의 보지 않고(에러율 1% 이하), 서버가 살아나면 30초 안에 다시 분산이 되는 것이다.

## 7.2 실험 방법

- lb에서 /health를 반복 요청하는 루프를 돌리고 응답 코드와 처리 서버를 로그로 남겼다.
- 루프가 도는 중에 web1에서 `sudo systemctl stop strike`로 앱을 멈추고, 약 20초 뒤 다시 start했다.
- 같은 실험을 두 번 했다. 먼저 현재 설정(개선 후)으로 하고, 그 다음 일부러 설정을 약하게 만든 상태(개선 전: max_fails 없음, proxy_next_upstream off)로 해서 비교했다. 실험 후 설정은 원래대로 되돌렸다.
- 로그는 저장소의 scenarios/s1_after.log, s1_before.log에 있다. 시각은 VM 기준 UTC다.

![S1 장애 시 요청 흐름](img/s1.png){width=85%}

## 7.3 타임라인 (개선 후 설정)

| 시각(UTC) | 이벤트 |
|---|---|
| 19:27 직전 | 요청 루프 시작, web1/web2 번갈아 응답 |
| 19:27:18 | web1 strike 서비스 중지 |
| 19:27:18 ~ | 첫 실패 요청은 Nginx가 web2로 재시도해 200 응답, web1은 max_fails 도달 후 5초간 제외 |
| 19:27:18 ~ 19:27:40 | 모든 요청을 web2가 처리, 에러 없음 |
| 19:27:40 | web1 서비스 재시작 |
| 19:27:40 ~ | fail_timeout 지난 뒤 web1이 다시 분산에 포함 |

## 7.4 전후 비교

| 항목 | 개선 전 (재시도 off) | 개선 후 (현재 설정) |
|---|---|---|
| 장애 구간 | 19:33:58 ~ 19:34:17 (19초) | 19:27:18 ~ 19:27:40 (22초) |
| 총 요청 | 525건 | 516건 |
| 200 응답 | 523건 | 516건 |
| 502 응답 | 2건 (19:33:58, 19:34:09) | 0건 |
| 에러율 | 0.38% | 0% |

개선 전에도 에러율은 1% 아래였지만, 에러가 난 시점이 흥미로웠다. 첫 502는 장애 직후 첫 요청이고, 두 번째 502는 정확히 약 11초 뒤였다. Nginx 기본값이 max_fails=1, fail_timeout=10s라서 10초가 지나자 죽은 web1에 한 번 더 요청을 보내본 것이고, 재시도가 꺼져 있으니 그게 그대로 사용자에게 502로 나간 것이다. 개선 후에는 같은 상황에서 실패한 요청을 web2로 다시 보내서 사용자는 에러를 보지 않았다.

## 7.5 포스트모템

- **원인**: 앱 프로세스 중지(실험으로 유발). 실제라면 앱 크래시, 메모리 부족, 배포 실수 등이 해당된다.
- **탐지**: 클라이언트 응답 코드, Nginx error.log의 connect() failed 로그. 자동 알림은 없었다.
- **잘한 점**: upstream 재시도와 실패 서버 제외 설정만으로 사용자 에러를 0으로 만들었다. systemd의 Restart=always도 걸려 있어서 프로세스가 비정상 종료되면 자동으로 다시 뜬다(이번 실험은 수동 stop이라 해당 없음).
- **아쉬운 점**: 탐지를 사람이 로그를 보고 했다. 7주차에 써본 Prometheus/Grafana를 이번 구성에 넣지 못해서 알림이 없다. 또 POST /reserve는 비멱등 요청이라 Nginx가 기본적으로 재시도하지 않는다. 쓰기 요청 중에 서버가 죽으면 사용자가 에러를 볼 수 있다.
- **후속 조치**: 모니터링과 알림 추가(5xx 비율, upstream 다운), 예매 요청에 멱등 키를 두고 안전하게 재시도할 수 있게 하기, lb 이중화.

# 8. 시나리오 S4: 보안 사고(시크릿 유출)

## 8.1 상황과 목표

개발자가 백업 스크립트에 AWS 액세스 키를 하드코딩한 채 커밋하는 상황을 가정했다. 공개 저장소에 올라가면 봇이 몇 분 안에 키를 긁어가서 악용할 수 있다. 목표는 (1) 이미 커밋된 시크릿을 탐지하고, (2) 코드에서 시크릿을 빼고, (3) 같은 실수가 다시 커밋되는 것 자체를 막는 것이다.

실제 키를 쓰면 안 되기 때문에 7주차 자료에 나온 더미 형식의 AWS 키를 썼고, 제출 저장소(strike-infra)와 분리된 연습용 로컬 저장소(s4-demo)에서 진행했다. 이 연습 저장소는 공개하지 않았다.

## 8.2 타임라인

시각은 로컬 PC 기준(KST)이며 터미널 기록을 보고 적은 근사치다.

| 시각(KST) | 이벤트 |
|---|---|
| 04:45경 | s4-demo에 더미 AWS 키가 하드코딩된 backup.py 커밋 (사고 발생) |
| 04:46경 | `gitleaks detect` 실행 → aws-access-token 1건 탐지 (1커밋 스캔) |
| 04:47경 | 키를 환경변수(os.environ)에서 읽도록 수정 후 커밋 |
| 04:48경 | 재스캔: 2커밋 스캔, 여전히 leaks found: 1 → 코드에서 지워도 git 이력에 남아 있음을 확인 |
| 04:50경 | .git/hooks/pre-commit에 gitleaks 훅 설치, 다시 키를 넣고 커밋 시도 → "secret detected, commit blocked"로 커밋 차단 |
| 04:52경 | 제출 저장소 strike-infra 전체 이력 스캔 → 4커밋, no leaks found |

## 8.3 전후 비교

| 항목 | 대응 전 | 대응 후 |
|---|---|---|
| 하드코딩된 키 커밋 | 그대로 커밋됨 | pre-commit 훅이 커밋 자체를 차단 |
| 코드 내 키 | backup.py에 평문 | 환경변수로 주입 |
| 이력 스캔 결과 | leaks found: 1 | 코드 수정만으로는 여전히 1 (이력 정리 필요) |
| 제출 저장소 | - | gitleaks 4커밋 no leaks found |

## 8.4 실제 서비스에서 적용한 것

연습 저장소와 별개로, 제출한 스트라이크 인프라에는 다음을 적용했다.

- Redis 비밀번호는 코드와 저장소에 없고, 각 web VM의 /etc/strike/app.env(권한 600)에만 있다. systemd의 EnvironmentFile로 읽는다. 배포 스크립트도 비밀번호를 Read-Host로 입력받아서 파일에 남기지 않는다.
- terraform.tfvars, *.tfstate, .terraform/, *.pem, .env 등은 .gitignore로 제외했고 api_key/secret_key 변수는 sensitive로 표시해 plan 출력에 나오지 않게 했다.
- VM 기본 비밀번호 변수를 아예 없애고 SSH 키 로그인만 허용했다.
- Redis 6379 포트는 data VM의 ufw로 web1, web2 IP에서만 허용했다. lb에서 접속을 시도하면 막히고 web1에서는 열리는 것을 확인했다.

## 8.5 포스트모템

- **원인**: 개발 편의를 위해 키를 코드에 직접 넣음. 커밋 전에 검사하는 장치가 없었음.
- **영향(가정)**: 공개 저장소였다면 키 탈취 → 클라우드 리소스 무단 사용과 요금 폭탄, 백업 데이터 유출.
- **가장 중요한 교훈**: 코드에서 키를 지우는 것으로는 끝나지 않는다. git 이력에 남아 있기 때문에 (1) 키를 즉시 폐기·재발급하는 것이 먼저고, (2) 필요하면 git filter-repo 같은 도구로 이력을 정리해야 한다. 이번에는 더미 키라 폐기 절차는 생략했고, 이력 정리도 하지 않았다.
- **재발 방지**: pre-commit 훅(로컬), 그리고 원래는 CI에서도 gitleaks를 돌려 훅을 우회한 커밋도 잡아야 한다. CI는 이번에 만들지 못했다.
- **재현하지 못한 부분**: 탈취된 키로 비정상 외부 통신이 생기는 단계(이상 egress 탐지)는 재현하지 않았다.

# 9. 백업과 복구 (RPO / RTO)

## 9.1 백업 방식

data VM에 /etc/cron.d/strike-backup을 만들어 15분마다 Redis SAVE를 실행하고 dump.rdb를 /var/backups/strike/dump-HHMM.rdb로 복사한다. 15분 주기라서 최악의 경우 15분치 예매 데이터를 잃을 수 있고, 이것이 RPO 15분의 근거다. (이 cron 파일에는 Redis 비밀번호가 들어 있어서 저장소에는 올리지 않았다.)

## 9.2 복구 테스트

| 시각(UTC) | 이벤트 |
|---|---|
| 20:46:46 | SAVE 후 백업 복사 (dump-2046.rdb, 215B). 이때 경기 5 잔여 좌석은 195 |
| 직후 | `DEL seats:5`로 데이터 손실을 유발 → 조회 시 nil |
| 20:47:40 | 복구 시작: redis 중지, 백업 파일을 dump.rdb로 덮어쓰기, redis 시작 |
| 20:48:01 | 복구 완료: seats:5 = 195 확인, lb를 거친 /seats 조회도 left 195 |

Redis 복구만 놓고 보면 약 21초가 걸렸다. VM 자체가 날아간 경우에는 Terraform 재생성 + cloud-init + 배포 + 백업 복원까지 약 6~7분 정도로 예상되며, 둘 다 RTO 목표 30분 안이다. 다만 백업 파일이 data VM 안에만 있어서 VM이 통째로 사라지면 백업도 같이 사라진다. 실제로는 오브젝트 스토리지 같은 다른 위치에 복사해야 한다. cron이 실제로 15분마다 도는지도 첫 실행까지 확인하지는 못했다.

# 10. 보안 정리

| 영역 | 적용 내용 | 확인 방법 |
|---|---|---|
| 접속 | SSH 키 인증만 허용, 비밀번호 로그인 비활성화, 기본 비밀번호 변수 제거 | sshd -T에서 passwordauthentication no |
| 네트워크 | data VM ufw: 22 + 6379(web 2대만). lb ufw: 22, 80, 443 | lb에서 6379 접속 차단, web1에서 PONG |
| 시크릿 | Redis 비밀번호 app.env(600), 배포 시 입력받음, tfvars/tfstate gitignore, sensitive 변수 | gitleaks no leaks found |
| 데이터 | Redis requirepass, 테스트용 가짜 데이터만 사용 | - |
| 공급망/IaC | Trivy config, terraform validate | 오설정 0건 (규칙 범위 한계 있음) |
| 보고서 | IP 끝자리, 비밀번호, 계정 정보는 가림 | - |

부족한 점도 있다. web VM에는 ufw를 걸지 않아서 5000번 포트가 Shared Network 안에서 열려 있다. lb를 거치지 않고 직접 붙을 수 있다는 뜻이라 web의 5000번도 lb IP에서만 받도록 막아야 한다. TLS도 적용하지 않았다.

# 11. 비용과 상용화

## 11.1 비용 추정

Solid Cloud는 학교 자원이라 비용이 들지 않아서, 같은 구성을 AWS 서울 리전에 올린다고 가정하고 계산했다. Small 오퍼링(1 vCPU, 2GB 정도)과 비슷한 t3.small을 기준으로 했다.

| 항목 | 단가 | 수량 | 월 비용 |
|---|---|---|---|
| EC2 t3.small (ap-northeast-2, 온디맨드) | 시간당 $0.0260 (월 약 $18.98) | 4대 | 약 $75.9 |
| EBS, 데이터 전송 | - | - | 계산에서 제외 |

시즌권 5,000명 기준으로 나누면 1인당 월 약 $0.015이다. 다만 이 서비스는 1년에 며칠만 트래픽이 몰리기 때문에, 상시 4대를 켜두기보다는 평소엔 최소 구성으로 두고 예매 오픈 전에만 web을 늘리는 방식이 훨씬 싸다. 1년 약정(Reserved/Savings Plan)도 고려할 수 있다.

## 11.2 상용화하려면

- lb와 data의 SPOF 제거: 관리형 로드밸런서(ALB), 관리형 Redis(ElastiCache) 다중 AZ
- 오픈 시각에 맞춘 예약 스케일아웃 + 대기열(가상 대기실)로 폭주 제어
- HTTPS, WAF, 봇 차단(매크로 예매 방지), 1인당 예매 수 제한
- 실제 결제 연동 시 결제 실패·취소와 좌석 반환 처리, 감사 로그
- Prometheus/Grafana 같은 모니터링과 알림, SLO 기반 에러 버짓 운영
- CI/CD에 terraform plan, gitleaks, Trivy를 넣어 리뷰 전에 자동 검사

# 12. AI 활용

설계 검토, Terraform 코드와 배포 스크립트 초안, 에러 원인 분석, 보고서 구성 정리에 AI(Claude)를 썼다. API 키나 비밀번호, 실제 tfvars 값은 대화에 입력하지 않았고, 테스트용 비밀번호도 보고서와 저장소에는 넣지 않았다.

AI가 틀렸거나 그대로 따르면 문제가 됐던 경우도 있어서 정리해 둔다. 자세한 기록은 저장소의 ai-log.md에 있다.

| 상황 | AI의 제안 | 실제 결과와 내가 한 조치 |
|---|---|---|
| git add 경로 | .terraform.lock.hcl 경로를 잘못 안내 | 에러 확인 후 `git add terraform`으로 폴더 단위 추가 |
| S4 더미 키 | 형식이 맞지 않는 더미 키를 만들어줌 | gitleaks가 탐지하지 못함 → 7주차 자료의 더미 키 형식으로 바꿔 재실험 |
| terraform plan 예측 | sensitive 지정 후 "No changes"가 나올 거라고 함 | 실제로는 user_data 4건 in-place 변경이 표시됨. 값이 바뀐 건 아니라 apply하지 않음 |
| 배포 스크립트 | cloud-init 완료와 IP 고정을 전제로 작성 | IP가 바뀌어 lb에 data용 ufw가 걸리고 80번이 막힘 → IP 수정, 규칙 정리, 직접 cloud-init 완료 확인 |
| 연결 테스트 | lb에서 redis-cli로 테스트하라고 함 | lb에는 redis-cli가 없음(exit 127) → bash /dev/tcp로 포트 확인 |
| 일정 | 마감을 "2주 내외"로 잘못 말함 | 과제 안내문을 다시 보고 14주차 수업일 정오 마감으로 정정 |

느낀 점은, AI가 써준 명령어가 "어떤 VM에서" 실행되는지, 그리고 환경이 바뀌었을 때(재생성 후 IP 변경)도 맞는지는 내가 직접 확인해야 한다는 것이다. 특히 ufw 사고는 명령어 자체는 맞았는데 대상이 틀려서 생긴 문제였다.

# 13. 한계와 회고

## 13.1 한계

- lb와 data가 단일 장애점으로 남았다.
- Isolated Network와 포트포워딩을 쓰지 않고 Shared Network에 바로 올렸다. web의 5000번 포트도 막지 않았다.
- TLS를 적용하지 않았다.
- 모니터링(Prometheus/Grafana)과 알림을 최종 구성에 넣지 못해서 장애 탐지가 수동이다.
- 부하 테스트를 lb 안에서 돌려 네트워크 구간이 빠졌고, 요청 수도 산정치보다 작다.
- Policy as Code, CI 파이프라인을 만들지 못했다. Trivy도 CloudStack 규칙이 거의 없어 실질적인 검사가 약했다.
- 백업이 같은 VM에만 저장되고, cron 자동 실행을 끝까지 확인하지 못했다.
- S4의 이상 외부 통신 탐지 단계와 이력 정리(filter-repo)는 하지 않았다.
- 배포 스크립트에 IP가 하드코딩돼 있어 재생성 때 직접 고쳐야 한다.

## 13.2 회고

7주차까지는 실습마다 콘솔에서 VM을 하나씩 만들고 설정했는데, 이번에 Terraform으로 4대를 한 번에 만들고 지웠다가 1분 남짓 만에 똑같이 다시 만드는 걸 보니 IaC를 왜 쓰는지 체감이 됐다. 반대로 IP처럼 재생성 때 바뀌는 값을 스크립트에 박아두면 "재현 가능한 인프라"가 쉽게 깨진다는 것도 ufw 사고로 몸소 배웠다.

S1에서 가장 기억에 남는 건 개선 전 실험의 두 번째 502였다. 처음엔 왜 장애 중간에 갑자기 에러가 하나 더 나는지 몰랐는데, 시각 차이가 약 10초인 걸 보고 Nginx의 fail_timeout 기본값 때문이라는 걸 알았다. 설정값 하나가 실제 사용자 에러로 이어진다는 걸 숫자로 확인한 게 이번 과제에서 가장 의미 있었다.

S4에서는 키를 코드에서 지웠는데도 gitleaks가 계속 잡아내는 걸 보고, 유출 대응의 첫 단계는 코드 수정이 아니라 키 폐기라는 걸 확실히 알게 됐다.

시간이 더 있었다면 lb를 keepalived로 이중화하고, Isolated Network로 옮기고, 7주차에 했던 모니터링을 붙여서 장애 탐지까지 자동으로 되게 만들고 싶다.

# 부록 A. 저장소 구조

저장소 주소: https://github.com/bdbboi/strike-infra

| 경로 | 내용 |
|---|---|
| terraform/ | provider.tf, variables.tf, data.tf, main.tf, outputs.tf, templates/cloud-init.tftpl, terraform.tfvars.example |
| app/app.py | Flask 예매 앱 |
| config/strike.service | systemd 유닛 |
| config/nginx-strike.conf | Nginx upstream, 캐시, 재시도 설정 |
| scripts/deploy.ps1 | Redis·앱·Nginx 배포 스크립트 |
| tests/load_test.sh | 부하 테스트 명령 (ab) |
| scenarios/ | S1 로그(s1_before.log, s1_after.log), S1·S4·백업 시나리오 기록 |
| evidence/ | 캡처 (IP, 키, 계정 정보는 가림) |
| docs/ | REPORT.md, REPORT.pdf, 그림 |
| README.md, ai-log.md, THIRD_PARTY.md | 실행 방법, AI 활용 기록, 사용한 오픈소스 목록 |

# 부록 B. 재현 방법

저장소: https://github.com/bdbboi/strike-infra

1. `git clone https://github.com/bdbboi/strike-infra.git`으로 저장소를 받는다.
1. terraform/terraform.tfvars.example을 terraform.tfvars로 복사하고 API 키, 네트워크 ID, SSH 공개키를 넣는다(저장소에는 올리지 않는다).
2. VPN을 연결한 뒤 terraform 폴더에서 `terraform init`, `terraform plan`, `terraform apply`를 실행한다.
3. `terraform output vm_ips`로 IP를 확인하고 scripts/deploy.ps1의 IP 변수를 맞춘다.
4. 각 VM에서 `cloud-init status --wait`가 done이 될 때까지 기다린다.
5. `scripts/deploy.ps1`을 실행하고 Redis 비밀번호를 입력한다.
6. `curl http://<lb IP>/health`, `/games`로 동작을 확인하고, lb VM에서 `bash tests/load_test.sh`로 부하 테스트를 한다.
7. 정리할 때는 `terraform destroy`를 실행한다.

# 참고 자료

- 인프라 설계 및 구축 수업 자료 (1~14주차 실습·이론)
- HashiCorp, Terraform CloudStack Provider 문서
- Nginx 공식 문서: ngx_http_upstream_module, ngx_http_proxy_module
- Redis 공식 문서: Persistence(RDB)
- gitleaks, Trivy 공식 저장소
- AWS EC2 t3.small ap-northeast-2 온디맨드 가격: DoiT 및 Holori 가격 비교 페이지 (2026년 12월 조회)
