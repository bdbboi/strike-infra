# 스트라이크 (Strike) 인프라

가상 야구단 **단국 베어스** 시즌권 예매 서비스를 Solid Cloud(CloudStack)에 Terraform으로 구축한 최종 과제 저장소입니다.

- 과목: 인프라 설계 및 구축 / 32224744 최정연
- 저장소: https://github.com/bdbboi/strike-infra
- 보고서: [docs/REPORT.md](docs/REPORT.md) ([PDF](docs/REPORT.pdf))

## 소개

시즌권 예매는 평소엔 조용하다가 오픈 직후 10분에 요청이 몰리는 서비스입니다. 그래서 **성능·확장(1순위)**, **가용성(2순위)** 을 우선으로 설계했고, 같은 좌석이 두 번 팔리지 않는 것(중복 예매 0건)을 반드시 지킬 조건으로 두었습니다.

- 기능: 경기 목록 조회, 잔여 좌석 조회, 좌석 예매(매진 시 409)
- 시나리오: S1 웹 서버 장애, S4 보안 사고(시크릿 유출)
- 데이터: 실제 개인정보 없이 테스트용 데이터만 사용

## 구성도

![구성도](docs/img/arch.png)

| VM | 역할 | 구성 |
|---|---|---|
| strike-lb | 진입점 | Nginx 리버스 프록시, upstream 2대, proxy_cache |
| strike-web1, web2 | 앱 서버 | Flask(systemd), 포트 5000 |
| strike-data | 데이터 | Redis(비밀번호 인증, web 2대만 ufw 허용), 15분 백업 |

- 조회(/games, /seats)는 Nginx 캐시로 흡수
- 예매는 Redis DECR 한 번으로 처리해 중복 판매 방지
- 웹 서버 장애 시 Nginx가 실패 서버를 빼고 다른 서버로 재시도

## 주요 수치

| 항목 | 결과 |
|---|---|
| GET /games (캐시) | 17,422 RPS, p95 3ms, 실패 0 |
| GET /health (캐시 없음, 2대 분산) | 2,381 RPS, p95 26ms, 실패 0 |
| POST /reserve (200석에 300건) | p95 19ms, 성공 200 / 매진 409 100건, **중복 예매 0건** |
| S1 웹 1대 장애 (개선 전 → 후) | 에러 2건(0.38%) → **0건(0%)** |
| S4 시크릿 유출 | gitleaks로 탐지, pre-commit 훅으로 커밋 차단 |
| 인프라 재생성 | destroy 22.2초, apply 67.8초, 배포 55.6초 |
| Redis 백업 복구 | 약 21초 (RPO 15분 / RTO 30분 목표 이내) |

부하 테스트는 lb VM 안에서 실행해 네트워크 구간이 빠진 수치입니다. 자세한 조건과 해석은 보고서 6장을 참고하세요.

## 폴더 구조

```
strike-infra/
├── README.md          # 소개, 구성도, 주요 수치, 실행 방법
├── docs/              # REPORT.md, REPORT.pdf, 그림
├── terraform/         # 인프라 코드 (provider, variables, data, main, outputs, cloud-init 템플릿, tfvars.example)
├── app/               # Flask 예매 앱
├── config/            # systemd 유닛, Nginx 설정
├── scripts/           # 배포 스크립트 (deploy.ps1)
├── tests/             # 부하 테스트 명령
├── scenarios/         # S1, S4, 백업 시나리오 기록
├── evidence/          # 캡처 (IP, 키, 계정 정보는 가림)
├── ai-log.md          # AI 활용 기록
└── THIRD_PARTY.md     # 사용한 오픈소스
```

## 실행 방법

준비물: Terraform 1.0 이상, Solid Cloud API 키와 VPN, SSH 키(`ssh-keygen -t ed25519`), PowerShell + OpenSSH

1. 저장소 받기
   ```
   git clone https://github.com/bdbboi/strike-infra.git
   cd strike-infra
   ```
2. 설정 파일 만들기: `terraform/terraform.tfvars.example`을 `terraform.tfvars`로 복사하고 API 키, 네트워크 ID, SSH 공개키를 채웁니다. (커밋 금지, .gitignore 처리됨)
3. VPN 연결 후 VM 생성
   ```
   cd terraform
   terraform init
   terraform plan
   terraform apply
   terraform output vm_ips
   ```
4. 출력된 IP로 `scripts/deploy.ps1` 맨 위 IP 변수를 맞추고, 각 VM에서 `cloud-init status --wait`가 done인지 확인합니다.
5. 배포: `scripts\deploy.ps1` 실행 후 Redis 비밀번호 입력 (파일에 남지 않고 각 web VM의 /etc/strike/app.env에만 저장)
6. 확인: `curl http://<lb IP>/health`, `curl http://<lb IP>/games`
7. 부하 테스트: lb VM에서 `bash tests/load_test.sh`
8. 정리: `terraform destroy`

## 시크릿 관리

- terraform.tfvars, tfstate, .env, 키 파일은 .gitignore로 제외
- 커밋 전 gitleaks 검사, 저장소 전체 이력 no leaks found
- VM은 SSH 키 로그인만 허용(비밀번호 로그인 비활성화)

## 한계

lb와 data가 단일 장애점이고, TLS·모니터링·Policy as Code(정책 파일)는 적용하지 못했습니다. 자세한 내용은 보고서 13장을 참고하세요.
