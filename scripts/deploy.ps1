# 재생성 후 앱·설정 복구 스크립트
$LB   = "10.0.13.110"
$WEB1 = "10.0.13.109"
$WEB2 = "10.0.13.108"
$DATA = "10.0.13.107"
$REDIS_PW = Read-Host "Redis password"   

$ssh = @("-o","StrictHostKeyChecking=accept-new")

# 1) data: Redis
ssh @ssh ubuntu@$DATA "cloud-init status --wait >/dev/null; sudo sed -i 's/^bind .*/bind 0.0.0.0/' /etc/redis/redis.conf; sudo sed -i 's/^# requirepass .*/requirepass $REDIS_PW/' /etc/redis/redis.conf; sudo sed -i 's/^protected-mode yes/protected-mode no/' /etc/redis/redis.conf; sudo systemctl restart redis-server; sudo ufw allow 22/tcp; sudo ufw allow from $WEB1 to any port 6379 proto tcp; sudo ufw allow from $WEB2 to any port 6379 proto tcp; sudo ufw default deny incoming; sudo ufw --force enable"

# 2) web1, web2: 앱 + 서비스
foreach ($h in @($WEB1,$WEB2)) {
  scp @ssh app\app.py ubuntu@${h}:/home/ubuntu/app.py
  scp @ssh config\strike.service ubuntu@${h}:/home/ubuntu/strike.service
  ssh @ssh ubuntu@$h "cloud-init status --wait >/dev/null; sudo mkdir -p /etc/strike; printf 'REDIS_PASSWORD=$REDIS_PW\nREDIS_HOST=$DATA\n' | sudo tee /etc/strike/app.env >/dev/null; sudo chmod 600 /etc/strike/app.env; sudo mv /home/ubuntu/strike.service /etc/systemd/system/strike.service; sudo systemctl daemon-reload; sudo systemctl enable --now strike"
}

# 3) lb: Nginx
scp @ssh config\nginx-strike.conf ubuntu@${LB}:/home/ubuntu/strike
ssh @ssh ubuntu@$LB "cloud-init status --wait >/dev/null; sudo mkdir -p /var/cache/nginx/strike; grep -q proxy_cache_path /etc/nginx/nginx.conf || sudo sed -i '/^http {/a\    proxy_cache_path /var/cache/nginx/strike levels=1:2 keys_zone=strike:10m max_size=100m inactive=60m;' /etc/nginx/nginx.conf; sudo mv /home/ubuntu/strike /etc/nginx/sites-available/strike; sudo ln -sf /etc/nginx/sites-available/strike /etc/nginx/sites-enabled/strike; sudo rm -f /etc/nginx/sites-enabled/default; sudo nginx -t && sudo systemctl reload nginx"

# 4) 확인
curl.exe -s http://$LB/health
curl.exe -s "http://$LB/seats?game=1"