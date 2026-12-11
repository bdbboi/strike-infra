# AI 활용 기록

사용한 AI: Claude (Anthropic)
쓴 곳: 설계 검토, Terraform/배포 스크립트 초안, 에러 원인 분석, 보고서 구성
입력하지 않은 것: API 키, 비밀번호, 실제 terraform.tfvars 값 (필요한 부분은 항상 가짜 값이나 자리표시자로 대체)

## 활용 내역

| 단계 | 요청 내용 | 받은 결과 | 내가 한 확인/수정 |
|---|---|---|---|
| 주제·범위 | 7주차까지 내용으로 할 만한 서비스와 규모 | 시즌권 예매, VM 4대 구성 제안 | 직접 시간 안에 가능한 규모로 줄이고 구단 이름 정함 |
| Terraform | 4대 VM을 for_each로 만드는 코드 | provider, data, main, cloud-init 템플릿 | 파일이 저장 안 된 문제를 직접 찾아 해결, 기본 비밀번호 변수 제거 |
| 앱/Nginx | Flask+Redis 예매 앱, 캐시/재시도 설정 | app.py, nginx-strike.conf | MISS/HIT, /health 분산을 직접 curl로 확인 |
| 배포 스크립트 | VM별 설정 자동화 | deploy.ps1 | IP 변경 문제로 직접 수정 (아래 오류 참고) |
| S1/S4 실험 | 장애 주입, gitleaks 실험 절차 | 단계별 명령어 | 실제로 실행해 로그와 수치를 직접 수집 |
| 보고서 | 안내문 구조에 맞춘 초안 | REPORT.md | 수치와 시각을 내 로그와 대조 |

## AI가 틀렸거나 문제가 됐던 부분

1. git add 경로를 `.terraform.lock.hcl`로 잘못 안내 → 에러 확인 후 `git add terraform`으로 폴더 단위 추가
2. S4용 더미 AWS 키가 gitleaks 형식에 안 맞아 탐지 안 됨 → 7주차 자료의 더미 키 형식으로 교체
3. sensitive 지정 후 `terraform plan`이 No changes일 거라고 예측했으나 user_data 4건 in-place 변경이 표시됨 → 값은 그대로라 apply하지 않음
4. 배포 스크립트가 cloud-init 완료와 IP 고정을 전제로 작성됨 → VM 재생성 후 IP가 바뀌어 lb에 data용 ufw가 걸려 80번이 막힘. IP 수정, lb에 80/443 허용, 잘못 들어간 6379 규칙 삭제
5. lb에서 redis-cli로 접속 테스트하라고 했으나 lb에는 redis-cli가 없음(exit 127) → bash /dev/tcp로 포트 확인
6. 제출 마감을 "2주 내외"로 잘못 말함 → 과제 안내문 확인 후 14주차 수업일 정오로 정정

## 배운 점

- AI가 준 명령어가 어느 VM에서 실행되는지, 환경이 바뀌어도 맞는지는 직접 확인해야 한다.
- AI의 예측("No changes일 것")은 실제 실행 결과로 검증해야 한다.
