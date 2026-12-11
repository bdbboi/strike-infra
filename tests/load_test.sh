#!/bin/bash
# 스트라이크 부하 테스트 (strike-lb VM 안에서 실행)
# 사용법: bash load_test.sh [대상 주소]   기본값 http://localhost
# 주의: 예매 테스트는 좌석을 실제로 차감한다 (경기 2번 200석 기준)

TARGET=${1:-http://localhost}

echo "== 1. 경기 목록 조회 (캐시) : 5000건, 동시 50"
ab -n 5000 -c 50 "$TARGET/games"

echo "== 2. 헬스 체크 (캐시 없음, web 2대 분산) : 3000건, 동시 50"
ab -n 3000 -c 50 "$TARGET/health"

echo "== 3. 예매 (경기 2번, 200석에 300건) : 동시 30"
# 매진(409) 100건이 정상. ab의 Failed(Length)는 응답 길이 차이라 오류 아님
ab -n 300 -c 30 -m POST "$TARGET/reserve?game=2"

echo "== 4. 예매 후 잔여 좌석 확인 (0이어야 중복 예매 없음)"
curl -s "$TARGET/seats?game=2"; echo
