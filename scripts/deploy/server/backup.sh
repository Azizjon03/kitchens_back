#!/usr/bin/env bash
# Kitchens.uz — kunlik zaxira: PostgreSQL dump + media fayllar + .env.
# Cron (deploy foydalanuvchisi) har kuni 03:00 da ishga tushiradi. Qo'lda:
#   bash /var/www/kitchens/scripts/deploy/server/backup.sh
#
# Tiklash:
#   gunzip -c db-YYYYmmdd-HHMM.sql.gz | psql -h 127.0.0.1 -U kitchens kitchens
#   tar -xzf media-YYYYmmdd-HHMM.tar.gz -C /var/www/kitchens/backend/storage/app
#
# DIQQAT: zaxira shu serverning o'zida turadi. Server yo'qolsa zaxira ham yo'qoladi —
# README'dagi "Serverdan tashqariga nusxa" bo'limini sozlang.
set -euo pipefail

APP_DIR="${APP_DIR:-/var/www/kitchens}"
DEST="${DEST:-/var/backups/kitchens}"
KEEP_DAYS="${KEEP_DAYS:-14}"
TS="$(date +%Y%m%d-%H%M)"
ENV_FILE="${APP_DIR}/backend/.env"

env_get() { grep -E "^$1=" "${ENV_FILE}" | tail -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'; }

mkdir -p "${DEST}"
umask 077

PGPASSWORD="$(env_get DB_PASSWORD)"
export PGPASSWORD
pg_dump -h "$(env_get DB_HOST)" -p "$(env_get DB_PORT)" -U "$(env_get DB_USERNAME)" \
  --no-owner --no-privileges "$(env_get DB_DATABASE)" | gzip -6 > "${DEST}/db-${TS}.sql.gz.part"
mv "${DEST}/db-${TS}.sql.gz.part" "${DEST}/db-${TS}.sql.gz"

if [[ -d "${APP_DIR}/backend/storage/app/media" ]]; then
  tar -czf "${DEST}/media-${TS}.tar.gz" -C "${APP_DIR}/backend/storage/app" media
fi
cp "${ENV_FILE}" "${DEST}/env-${TS}"

find "${DEST}" -maxdepth 1 -type f \( -name 'db-*.sql.gz' -o -name 'media-*.tar.gz' -o -name 'env-*' \) \
  -mtime +"${KEEP_DAYS}" -delete

echo "$(date '+%F %T') OK: db-${TS}.sql.gz ($(du -h "${DEST}/db-${TS}.sql.gz" | cut -f1))"
