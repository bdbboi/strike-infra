# 스트라이크 (Strike) 인프라

가상 야구단 "단국 베어스" 시즌권 예매 서비스를 Solid Cloud(CloudStack)에 Terraform으로 구축한 최종 과제 저장소입니다.
(인프라 설계 및 구축, 32224744 최정연)

- 저장소: https://github.com/bdbboi/strike-infra

- 우선순위: 성능·확장 > 가용성
- 시나리오: S1(웹 서버 장애), S4(보안 사고: 시크릿 유출)
- 구성: VM 4대 (lb 1, web 2, data 1), Shared Network
- 자세한 설명은 보고서를 참고하세요.

## 구조

| 경로 | 내용 |
|---|---|
| terraform/ | provider, variables, data, main, outputs, templates/cloud-init.tftpl, terraform.tfvars.example |
| app/app.py | Flask 예매 앱 (Redis 사용) |
| config/ | strike.service(systemd), nginx-strike.conf |
| scripts/deploy.ps1 | Redis, 앱, Nginx 배포 스크립트 (PowerShell) |
| scenarios/ | S1 실험 로그 |
| docs/ | 보고서와 그림 |
| ai-log.md, THIRD_PARTY.md | AI 활용 기록, 사용한 오픈소스 목록 |

## 준비물

- Terraform 1.0 이상
- Solid Cloud API 키, Shared Network ID, VPN(OpenVPN) 연결
- SSH 키 한 쌍 (`ssh-keygen -t ed25519`)
- Windows PowerShell + OpenSSH 클라이언트 (deploy.ps1 실행용)

## 실행 방법

0. 저장소 받기
   ```
   git clone https://github.com/bdbboi/strike-infra.git
   cd strike-infra
   ```
1. 설정 파일 만들기
   ```
   cd terraform
   copy terraform.tfvars.example terraform.tfvars
   ```
   terraform.tfvars에 API 키, 네트워크 ID, SSH 공개키를 채웁니다. (이 파일은 커밋하지 않습니다.)
2. VPN을 연결하고 VM 생성
   ```
   terraform init
   terraform plan
   terraform apply
   ```
3. IP 확인: `terraform output vm_ips` 결과에 맞춰 scripts/deploy.ps1 맨 위의 IP 변수($LB, $WEB1, $WEB2, $DATA)를 고칩니다. VM을 다시 만들면 IP가 바뀔 수 있습니다.
4. 각 VM에서 cloud-init이 끝날 때까지 대기: `ssh ubuntu@<IP> "cloud-init status --wait"` 결과가 done이어야 합니다.
5. 배포: 저장소 루트에서 `scripts\deploy.ps1` 실행, Redis 비밀번호를 물어보면 입력합니다. (비밀번호는 파일에 저장되지 않고 각 web VM의 /etc/strike/app.env에만 기록됩니다.)
6. 확인
   ```
   curl http://<lb IP>/health
   curl http://<lb IP>/games
   ```
7. 정리: `terraform destroy`

## 시크릿 관리

- terraform.tfvars, tfstate, .env, 키 파일은 .gitignore로 제외했습니다.
- 커밋 전에 gitleaks로 검사합니다. (`gitleaks detect`)
- 저장소에는 가짜 값이 들어간 terraform.tfvars.example만 있습니다.

## 알려진 한계

lb와 data VM이 단일 장애점이고, TLS와 모니터링을 적용하지 못했습니다. 자세한 내용은 보고서 13장을 참고하세요.
