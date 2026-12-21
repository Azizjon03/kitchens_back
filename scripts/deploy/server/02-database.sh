#!/usr/bin/env bash
# Kitchens.uz — PostgreSQL bazasi va foydalanuvchisini yaratish.
#   sudo bash scripts/deploy/server/02-database.sh
# Parol avtomatik yaratiladi va faqat deploy foydalanuvchisi o'qiy oladigan
# /home/deploy/.kitchens-db-pass fayliga yoziladi (03-app.sh uni .env ga qo'yadi
# va faylni o'chiradi). Parol chatga yoki gitga YOZILMAYDI.
set -euo pipefail
if [[ $EUID -ne 0 ]]; then echo "Root sifatida ishga tushiring (sudo)."; exit 1; fi

DEPLOY_USER="${DEPLOY_USER:-deploy}"
DB_NAME="${DB_NAME:-kitchens}"
DB_USER="${DB_USER:-kitchens}"
PASS_FILE="/home/${DEPLOY_USER}/.kitchens-db-pass"

if [[ "$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='${DB_USER}'")" == "1" ]]; then
  echo "Foydalanuvchi ${DB_USER} allaqachon bor — o'zgartirilmadi."
else
  DB_PASS="$(openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 32)"
  sudo -u postgres psql -v ON_ERROR_STOP=1 -c "CREATE ROLE ${DB_USER} LOGIN PASSWORD '${DB_PASS}';"
  umask 077
  echo "${DB_PASS}" > "${PASS_FILE}"
  chown "${DEPLOY_USER}:${DEPLOY_USER}" "${PASS_FILE}"
  echo "Parol ${PASS_FILE} ga yozildi."
fi

if [[ "$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='${DB_NAME}'")" == "1" ]]; then
  echo "Baza ${DB_NAME} allaqachon bor."
else
  sudo -u postgres createdb -O "${DB_USER}" -E UTF8 -T template0 "${DB_NAME}"
  echo "Baza ${DB_NAME} yaratildi."
fi
