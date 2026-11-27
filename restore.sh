#!/usr/bin/env bash
# Uso: ./restore.sh <pasta-do-backup> <pasta-destino-nova> [projeto] [--teste]
# --teste: copia isolada (sem tunel, sem WhatsApp, sem SMTP, portas 3001/8081)
set -euo pipefail
umask 077
SRC="$(cd "$1" && pwd)"; DEST="$2"; PROJECT="${3:-chat}"; MODE="${4:-}"
[ -e "$DEST" ] && { echo "Destino ja existe: $DEST" >&2; exit 1; }
if docker volume ls -q | grep -qx "${PROJECT}_postgres_data"; then
  echo "Ja existe volume do projeto '$PROJECT'. Nada foi alterado." >&2; exit 1
fi
mkdir -p "$DEST"; cp -R "$SRC/files/." "$DEST/"; cd "$DEST"
chmod 644 compose.yml chatwoot/*.rb; chmod 755 chatwoot
dc() { docker compose -p "$PROJECT" "$@"; }
setenv() { sed "s|^$1=.*|$1=$2|" .env > .env.tmp && mv .env.tmp .env; }

if [ "$MODE" = "--teste" ]; then
  setenv FRONTEND_URL http://localhost:3001
  setenv SERVER_URL http://localhost:8081
  setenv CLOUDFLARE_TUNNEL_TOKEN ""
  setenv SMTP_HOST ""
  setenv SMTP_PASSWORD ""
  cat > compose.override.yml <<'YML'
services:
  chatwoot:
    ports: !override
      - "127.0.0.1:3001:3000"
  evolution_v2:
    ports: !override
      - "127.0.0.1:8081:8080"
  cloudflared:
    profiles: ["desligado"]
YML
fi

CHATDB="$(grep '^POSTGRES_DATABASE=' .env | cut -d= -f2)"
dc create postgres redis chatwoot evolution_v2
dc up -d --wait postgres redis
psql_() { dc exec -T postgres sh -c "psql -v ON_ERROR_STOP=1 -U \"\$POSTGRES_USER\" -d $1 -q"; }
dc exec -T postgres sh -c 'createdb -U "$POSTGRES_USER" evolution'
dc exec -T postgres sh -c "pg_restore -U \"\$POSTGRES_USER\" -d $CHATDB --no-owner --exit-on-error" < "$SRC/chatwoot.dump"
dc exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d evolution --no-owner --exit-on-error' < "$SRC/evolution.dump"

VOLUMES="chatwoot_data evolution_instancesv2"
if [ "$MODE" = "--teste" ]; then
  VOLUMES="chatwoot_data"   # nao leva a sessao do WhatsApp
  psql_ evolution <<'SQL'
DELETE FROM "Session";
UPDATE "Instance" SET "connectionStatus" = 'close';
UPDATE "Chatwoot" SET url = 'http://chatwoot:3000';
SQL
  psql_ "$CHATDB" <<'SQL'
UPDATE channel_api SET webhook_url = replace(webhook_url, 'https://evo.3dbueno.com.br', 'http://evolution_v2:8080');
UPDATE webhooks SET url = 'http://disabled.invalid/' || id;
UPDATE channel_facebook_pages SET page_access_token = 'desativado-no-teste', user_access_token = 'desativado-no-teste';
SQL
fi
for v in $VOLUMES; do
  docker run --rm -v "${PROJECT}_$v:/data" -v "$SRC:/backup:ro" alpine tar xzf "/backup/$v.tgz" -C /data
done
dc up -d
