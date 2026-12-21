#!/usr/bin/env bash
# Kitchens.uz — yangilash (har safar yangi kod chiqqanda). DEPLOY foydalanuvchisi bilan:
#   bash /var/www/kitchens/scripts/deploy/server/deploy.sh
# Muayyan commit yoki branchga (masalan orqaga qaytish uchun):
#   REF=<commit-sha> bash /var/www/kitchens/scripts/deploy/server/deploy.sh
set -euo pipefail

APP_DIR="${APP_DIR:-/var/www/kitchens}"
BRANCH="${BRANCH:-main}"
REF="${REF:-origin/${BRANCH}}"
PHP_V="8.4"

if [[ "$(id -un)" == "root" ]]; then echo "deploy foydalanuvchisi bilan ishga tushiring: sudo -iu deploy"; exit 1; fi
cd "${APP_DIR}"

# Bir vaqtda ikkita deploy ketmasin
exec 9>/tmp/kitchens-deploy.lock
flock -n 9 || { echo "Boshqa deploy ishlayapti."; exit 1; }

PREV="$(git rev-parse HEAD)"
echo "==> Kod yangilanmoqda (${REF})"
git fetch --prune origin
git checkout --quiet --detach "${REF}" 2>/dev/null || git checkout --quiet "${REF}"
[[ "${REF}" == "origin/${BRANCH}" ]] && git checkout --quiet -B "${BRANCH}" "origin/${BRANCH}"
NEW="$(git rev-parse HEAD)"
echo "    ${PREV:0:8} -> ${NEW:0:8}"
echo "${PREV}" > .deploy-previous

changed() { [[ "${PREV}" == "${NEW}" ]] && return 1; ! git diff --quiet "${PREV}" "${NEW}" -- "$@"; }

cd backend
echo "==> Composer"
composer install --no-dev --prefer-dist --no-interaction --optimize-autoloader --quiet

echo "==> Migratsiya"
php artisan migrate --force

echo "==> Kesh"
php artisan optimize:clear >/dev/null
php artisan config:cache
php artisan route:cache
php artisan view:cache
php artisan event:cache

if changed frontend || [[ ! -f ../frontend/dist/index.html || "${FORCE_FRONTEND:-0}" == "1" ]]; then
  echo "==> Frontend build"
  cd ../frontend
  npm ci --no-audit --no-fund --silent
  rm -rf dist-next
  npm run build -- --outDir dist-next
  # Eski sahifa ochiq turgan foydalanuvchilar uchun eski chunk'larni saqlab qolamiz
  if [[ -d dist/assets ]]; then cp -Rn dist/assets/. dist-next/assets/ 2>/dev/null || true; fi
  rm -rf dist-prev && { [[ -d dist ]] && mv dist dist-prev || true; } && mv dist-next dist
  cd ../backend
else
  echo "==> Frontend o'zgarmagan — build o'tkazib yuborildi (majburlash: FORCE_FRONTEND=1)"
fi

echo "==> Xizmatlarni qayta yuklash"
sudo /usr/bin/systemctl reload php${PHP_V}-fpm        # opcache yangilanadi
sudo /usr/bin/systemctl restart kitchens-queue
sudo /usr/bin/systemctl restart kitchens-reverb

sleep 2
DOMAIN="$(grep '^APP_URL=' .env | cut -d= -f2- | tr -d '"')"
code="$(curl -s -o /dev/null -w '%{http_code}' "${DOMAIN}/up" || true)"
echo "==> ${DOMAIN}/up -> ${code}"
[[ "${code}" == "200" ]] || { echo "OGOHLANTIRISH: sog'liq tekshiruvi o'tmadi. Orqaga: REF=${PREV} bash $0"; exit 1; }
echo "Deploy tayyor: ${NEW:0:8}. Orqaga qaytish: REF=${PREV:0:8} bash $0"
