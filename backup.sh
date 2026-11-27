#!/usr/bin/env bash
# Uso: ./backup.sh [projeto] [--religar]
# Para os servicos antes do backup, para os dados nao mudarem durante a copia.
# Sem --religar eles ficam parados (migracao). Com --religar voltam ao final (backup de rotina).
set -euo pipefail
umask 077
cd "$(dirname "$0")"
PROJECT="chat"
RELIGAR=""
for arg in "$@"; do
  case "$arg" in
    --religar) RELIGAR=1 ;;
    -*) echo "Opcao desconhecida: $arg" >&2; exit 1 ;;
    *) PROJECT="$arg" ;;
  esac
done
OUT="$PWD/backup/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT/files"
docker compose -p "$PROJECT" stop cloudflared chatwoot sidekiq evolution_v2
# se o backup falhar ou terminar com --religar, sobe os servicos de novo
trap 'status=$?; if [ -n "$RELIGAR" ] || [ "$status" -ne 0 ]; then docker compose -p "$PROJECT" up -d; fi' EXIT
docker compose -p "$PROJECT" up -d --wait postgres
CHATDB="$(grep '^POSTGRES_DATABASE=' .env | cut -d= -f2)"
for db in "$CHATDB:chatwoot" "evolution:evolution"; do
  docker compose -p "$PROJECT" exec -T postgres sh -c "pg_dump -U \"\$POSTGRES_USER\" -Fc ${db%:*}" > "$OUT/${db#*:}.dump"
done
for v in chatwoot_data evolution_instancesv2; do
  docker run --rm -v "${PROJECT}_$v:/data:ro" -v "$OUT:/backup" alpine tar czf "/backup/$v.tgz" -C /data .
done
cp -R compose.yml .env chatwoot backup.sh restore.sh "$OUT/files/"
echo "$OUT"
[ -n "$RELIGAR" ] || echo "Servicos parados. Para religar: docker compose -p $PROJECT up -d" >&2
