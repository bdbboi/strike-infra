# 캡처 목록

IP, 키, 계정 정보는 가린 뒤 올립니다.

| 파일 이름 | 내용 |
|---|---|
| 01_terraform_apply.png | terraform apply 완료 (VM 4대 생성) |
| 02_solidcloud_vms.png | Solid Cloud 콘솔 VM 4대 목록 |
| 03_cache_hit.png | /games 두 번 요청 시 X-Cache-Status MISS → HIT |
| 04_health_balance.png | /health 응답이 web1, web2 번갈아 나옴 |
| 05_ab_games.png | /games 부하 테스트 결과 |
| 06_ab_reserve.png | /reserve 부하 테스트 + 잔여 좌석 0 |
| 07_s1_after.png | S1 개선 후 로그 (502 없음) |
| 08_s1_before.png | S1 개선 전 로그 (502 2건) |
| 09_s4_gitleaks.png | gitleaks 탐지 화면 |
| 10_s4_precommit_block.png | pre-commit 훅 커밋 차단 화면 |
| 11_backup_restore.png | 백업 복구 후 seats:5 = 195 |
| 12_ufw_data.png | data VM ufw status (6379는 web만 허용) |
| 13_destroy_apply.png | destroy / 재 apply 소요 시간 |
