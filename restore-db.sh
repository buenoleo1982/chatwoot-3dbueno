#!/usr/bin/env bash
# Restaura bancos (chatwoot e evolution) e arquivos anexos na stack desta pasta.
# Uso: ./restore-db.sh [pasta-do-backup]     (sem argumento usa o mais recente de backup/)
# ATENCAO: apaga os bancos atuais. Antes disso salva uma copia em backup/antes-restore-*.
set -euo pipefail
umask 077
cd "$(dirname "$0")"

[ -f .env ] || { echo "Falta o arquivo .env nesta pasta." >&2; exit 1; }
[ -f chatwoot/force_reply_to.rb ] || { echo "Falta chatwoot/force_reply_to.rb (veja o git)." >&2; exit 1; }
SRC="${1:-$(ls -d backup/[0-9]*/ 2>/dev/null | sort | tail -1)}"
SRC="${SRC%/}"
for f in chatwoot.dump evolution.dump chatwoot_data.tgz evolution_instancesv2.tgz; do
  [ -s "$SRC/$f" ] || { echo "Arquivo ausente ou vazio: $SRC/$f" >&2; exit 1; }
done
env_get() { grep "^$1=" .env | head -1 | cut -d= -f2- | tr -d '\r'; }
CHATDB="$(env_get POSTGRES_DATABASE)"
REDIS_PASS="$(env_get REDIS_PASSWORD)"

echo "Backup a restaurar: $SRC"
echo "Os bancos '$CHATDB' e 'evolution' desta stack serao APAGADOS e substituidos."
read -r -p "Digite RESTAURAR para continuar: " ok
[ "$ok" = "RESTAURAR" ] || { echo "Cancelado."; exit 1; }

docker compose stop cloudflared chatwoot sidekiq evolution_v2
docker compose up -d --wait postgres redis

sql() { docker compose exec -T postgres sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres -At -c "$1"' sh "$1"; }
SAFE="backup/antes-restore-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$SAFE"
for db in "$CHATDB:chatwoot" "evolution:evolution"; do
  name="${db%:*}"; file="${db#*:}.dump"
  if [ "$(sql "SELECT 1 FROM pg_database WHERE datname = '$name'")" = "1" ]; then
    docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -Fc "$1"' sh "$name" > "$SAFE/$file"
  fi
  sql "DROP DATABASE IF EXISTS \"$name\" WITH (FORCE)"
  sql "CREATE DATABASE \"$name\""
  echo "Restaurando banco $name..."
  docker compose exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d "$1" --no-owner --exit-on-error' sh "$name" < "$SRC/$file"
done

# limpa cache e filas antigas, que nao correspondem ao banco restaurado
docker compose exec -T -e REDISCLI_AUTH="$REDIS_PASS" redis valkey-cli flushall

echo "Restaurando anexos..."
docker compose run --rm --no-deps -T --entrypoint tar chatwoot xzf - -C /app/storage < "$SRC/chatwoot_data.tgz"
docker compose run --rm --no-deps -T --entrypoint tar evolution_v2 xzf - -C /evolution/instances < "$SRC/evolution_instancesv2.tgz"

docker compose up -d
echo "Pronto. Copia do estado anterior em $SAFE"
