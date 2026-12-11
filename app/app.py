import os, json, time, socket
import redis
from flask import Flask, jsonify, request

app = Flask(__name__)

# 시크릿은 코드에 안 적고 환경변수로 받는다
r = redis.Redis(
    host=os.environ.get("REDIS_HOST", "10.0.13.110"),
    port=6379,
    password=os.environ["REDIS_PASSWORD"],
    decode_responses=True,
)

GAMES = [{"id": i, "name": f"단국 베어스 홈경기 {i}", "date": f"2027-04-{i:02d}"} for i in range(1, 11)]
SEATS_PER_GAME = 200
HOST = socket.gethostname()

def init_seats():
    for g in GAMES:
        key = f"seats:{g['id']}"
        if not r.exists(key):
            r.set(key, SEATS_PER_GAME)

@app.route("/health")
def health():
    return jsonify(status="ok", host=HOST)

@app.route("/games")
def games():
    time.sleep(0.05)  # DB 조회 흉내
    resp = jsonify(games=GAMES, host=HOST)
    resp.headers["Cache-Control"] = "public, max-age=10"
    return resp

@app.route("/seats")
def seats():
    gid = request.args.get("game", "1")
    left = int(r.get(f"seats:{gid}") or 0)
    resp = jsonify(game=gid, left=left, host=HOST)
    resp.headers["Cache-Control"] = "public, max-age=3"
    return resp

@app.route("/reserve", methods=["POST"])
def reserve():
    gid = request.args.get("game", "1")
    left = r.decr(f"seats:{gid}")  # 원자적 감소 → 중복 판매 방지
    if left < 0:
        r.incr(f"seats:{gid}")
        return jsonify(ok=False, reason="sold out", host=HOST), 409
    return jsonify(ok=True, left=left, host=HOST)

if __name__ == "__main__":
    init_seats()
    app.run(host="0.0.0.0", port=5000)