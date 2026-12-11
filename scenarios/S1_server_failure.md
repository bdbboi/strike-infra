# S1 웹 서버 장애

- 상황: 예매 오픈 중 web1 앱 프로세스 중단
- 목표: 사용자 에러율 1% 이하, 서버 복귀 후 자동 재분산
- 방법: lb에서 /health 반복 요청 중 web1에서 `sudo systemctl stop strike` → 약 20초 후 `start`
- 로그: s1_before.log(재시도 off), s1_after.log(현재 설정), 시각은 UTC

| 항목 | 개선 전 (max_fails 없음, proxy_next_upstream off) | 개선 후 (max_fails=2, fail_timeout=5s, 재시도 on) |
|---|---|---|
| 장애 구간 | 19:33:58 ~ 19:34:17 | 19:27:18 ~ 19:27:40 |
| 총 요청 | 525 | 516 |
| 502 | 2건 (19:33:58, 19:34:09) | 0건 |
| 에러율 | 0.38% | 0% |

두 번째 502는 Nginx 기본 fail_timeout(10초)이 지나 죽은 web1에 다시 요청을 보낸 것. 포스트모템은 보고서 7장 참고.
