#!/usr/bin/env bash
# Deploys the relay to the VPS and (re)starts it with docker compose.
# Layout on the VPS mirrors the repo: /docker/brotato-relay/{relay,Pasha-Brotatogether/net}.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

HOST=${RELAY_DEPLOY_HOST:-root@93.127.163.226}
KEY=${RELAY_DEPLOY_KEY:-/home/octopusman/hostinger_agent_ssh/priv_host_ssh}
DEST=${RELAY_DEPLOY_DIR:-/docker/brotato-relay}
SSH=(ssh -i "$KEY" -o BatchMode=yes)

"${SSH[@]}" "$HOST" "mkdir -p '$DEST/relay' '$DEST/Pasha-Brotatogether/net'"
rsync -az --delete --copy-links -e "${SSH[*]}" relay/ "$HOST:$DEST/relay/"
rsync -az --delete -e "${SSH[*]}" Pasha-Brotatogether/net/ "$HOST:$DEST/Pasha-Brotatogether/net/"
"${SSH[@]}" "$HOST" "cd '$DEST' && docker compose -f relay/docker-compose.yml up -d --build"
sleep 3
"${SSH[@]}" "$HOST" "docker logs --tail 5 brotato-relay-relay-1"
