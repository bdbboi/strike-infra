# 백업·복구 (RPO / RTO)

- 백업: data VM cron으로 15분마다 Redis SAVE 후 /var/backups/strike/dump-HHMM.rdb 복사 (RPO 15분)
- cron 파일에는 비밀번호가 있어 저장소에 올리지 않음

| 시각(UTC) | 이벤트 |
|---|---|
| 20:46:46 | SAVE + 백업 (dump-2046.rdb), seats:5 = 195 |
| 직후 | `DEL seats:5`로 손실 유발 → nil |
| 20:47:40 | 복구 시작 (redis 중지 → 백업으로 덮어쓰기 → 시작) |
| 20:48:01 | 복구 완료, seats:5 = 195, /seats left 195 |

Redis 복구 약 21초, 전체 재구축(apply+cloud-init+배포) 약 6~7분으로 RTO 30분 이내.
