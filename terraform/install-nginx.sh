#!/bin/bash
# 서버가 처음 켜질 때 한 번 실행된다. 기록: /var/log/cloud-init-output.log
export DEBIAN_FRONTEND=noninteractive

# 부팅 직후에는 인터넷 연결이 늦을 수 있어 최대 30번 다시 시도한다.
for attempt in $(seq 1 30); do
  apt-get update && apt-get install -y nginx && break
  echo "nginx install attempt $attempt failed"
  sleep 10
done

# 어느 서버가 응답했는지 알 수 있게 서버 이름을 보여 준다.
echo "ha-web: $(hostname)" > /var/www/html/index.html
systemctl enable --now nginx
