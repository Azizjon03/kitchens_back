#!/usr/bin/env bash
# Kitchens.uz — kodni yuklash va birinchi marta sozlash. DEPLOY foydalanuvchisi bilan:
#   sudo -iu deploy
#   DOMAIN=kitchens.uz bash ~/kitchens-server/03-app.sh
#
# Talab: GitHub'da shu serverning deploy kaliti qo'shilgan bo'lsin (README, 3-qadam).
set -euo pipefail

DOMAIN="${DOMAIN:?DOMAIN=... bering, masalan DOMAIN=kitchens.uz}"
REPO="${REPO:-git@github.com:Azizjon03/kitchens_back.git}"
BRANCH="${BRANCH:-main}"
APP_DIR="${APP_DIR:-/var/www/kitchens}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PASS_FILE="${HOME}/.kitchens-db-pass"

if [[ "$(id -un)" == "root" ]]; then echo "Bu skriptni deploy foydalanuvchisi bilan ishga tushiring."; exit 1; fi

echo "==> Kod: ${REPO} (${BRANCH}) -> ${APP_DIR}"
if [[ ! -d "${APP_DIR}/.git" ]]; then
  git clone --branch "${BRANCH}" "${REPO}" "${APP_DIR}"
else
  git -C "${APP_DIR}" fetch origin "${BRANCH}" && git -C "${APP_DIR}" checkout "${BRANCH}" && git -C "${APP_DIR}" pull --ff-only
fi
cd "${APP_DIR}/backend"

echo "==> backend/.env"
if [[ ! -f .env ]]; then
  [[ -f "${PASS_FILE}" ]] || { echo "${PASS_FILE} topilmadi — avval 02-database.sh ni root bilan ishga tushiring."; exit 1; }
  DB_PASS="$(cat "${PASS_FILE}")"
  REVERB_KEY="$(openssl rand -hex 16)"
  REVERB_SECRET="$(openssl rand -hex 32)"
  sed -e "s/__DOMAIN__/${DOMAIN}/g" -e "s/__DB_PASS__/${DB_PASS}/" \
      -e "s/__REVERB_KEY__/${REVERB_KEY}/" -e "s/__REVERB_SECRET__/${REVERB_SECRET}/" \
      "${SCRIPT_DIR}/config/env.production.example" > .env
  chmod 640 .env
  rm -f "${PASS_FILE}"
else
  echo ".env allaqachon bor — tegilmadi."
fi

echo "==> Composer (production)"
composer install --no-dev --prefer-dist --no-interaction --optimize-autoloader
grep -q '^APP_KEY=base64' .env || php artisan key:generate --force

echo "==> Huquqlar (storage, bootstrap/cache)"
mkdir -p storage/app/media storage/logs storage/framework/{cache,sessions,views}
chgrp -R www-data storage bootstrap/cache
chmod -R ug+rwX storage bootstrap/cache
find storage bootstrap/cache -type d -exec chmod g+s {} +

echo "==> Migratsiya va boshlang'ich ma'lumot (tariflar + super admin)"
php artisan migrate --force
if [[ ! -f storage/.seeded ]]; then
  php artisan db:seed --force
  # Seeder super admin'ga 'password' qo'yadi — darhol tasodifiy parol bilan almashtiramiz.
  # Parol faqat SIZNING terminalingizda bir marta ko'rsatiladi: saqlab oling.
  SA_PASS="$(openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 16)"
  SA_PASS="${SA_PASS}" php artisan tinker --execute='App\Models\User::where("role","super_admin")->update(["password" => Illuminate\Support\Facades\Hash::make(getenv("SA_PASS"))]);'
  touch storage/.seeded
  echo
  echo "************************************************************"
  echo "  Super admin: +998906921469"
  echo "  Parol:       ${SA_PASS}"
  echo "  Saqlab oling (parol menejeriga). Chatga yubormang."
  echo "************************************************************"
  echo
fi

echo "==> Frontend build (VITE_* qiymatlari .env dan olinadi)"
REVERB_KEY_VAL="$(grep '^REVERB_APP_KEY=' .env | cut -d= -f2-)"
cat > ../frontend/.env.production.local <<ENV
VITE_REVERB_APP_KEY=${REVERB_KEY_VAL}
VITE_REVERB_HOST=${DOMAIN}
VITE_REVERB_PORT=443
VITE_REVERB_SCHEME=https
ENV
cd ../frontend
npm ci --no-audit --no-fund
npm run build
cd ../backend

echo "==> Kesh"
php artisan config:cache
php artisan route:cache
php artisan view:cache
php artisan event:cache

echo
echo "Tayyor. Keyingi qadam (root bilan): DOMAIN=${DOMAIN} bash 04-services.sh"
