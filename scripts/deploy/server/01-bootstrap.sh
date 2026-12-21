#!/usr/bin/env bash
# Kitchens.uz — yangi serverni tayyorlash (Docker'siz, Ubuntu 24.04 LTS).
# Root sifatida BIR MARTA ishga tushiriladi:
#   sudo bash scripts/deploy/server/01-bootstrap.sh
#
# O'rnatadi: swap (2 GB), deploy foydalanuvchisi, UFW, fail2ban, PHP 8.4-FPM
# (ondrej PPA), Composer, Nginx, PostgreSQL 16, Redis, Node.js 22, Certbot.
# Takroran ishga tushirish xavfsiz (idempotent).
set -euo pipefail

if [[ $EUID -ne 0 ]]; then echo "Root sifatida ishga tushiring (sudo)."; exit 1; fi

DEPLOY_USER="${DEPLOY_USER:-deploy}"
PHP_V="8.4"
SWAP_SIZE="${SWAP_SIZE:-2G}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

. /etc/os-release
if [[ "${ID}" != "ubuntu" ]]; then
  echo "Diqqat: skript Ubuntu 24.04 uchun yozilgan (sizda: ${PRETTY_NAME}). Davom etilmoqda..."
fi

export DEBIAN_FRONTEND=noninteractive

echo "==> Vaqt mintaqasi: Asia/Tashkent"
timedatectl set-timezone Asia/Tashkent || true

echo "==> Swap (${SWAP_SIZE})"
if [[ "$(swapon --show=NAME --noheadings)" != *"/swapfile"* ]]; then
  fallocate -l "${SWAP_SIZE}" /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
cat > /etc/sysctl.d/99-kitchens.conf <<'EOF'
vm.swappiness=10
vm.vfs_cache_pressure=50
# Redis uchun
vm.overcommit_memory=1
net.core.somaxconn=1024
EOF
sysctl --system >/dev/null

echo "==> Tizim paketlari"
apt-get update -y
apt-get upgrade -y
apt-get install -y software-properties-common ca-certificates curl gnupg git unzip zip \
  acl ufw fail2ban cron logrotate htop

echo "==> PHP ${PHP_V} (ondrej/php PPA) — Symfony 8 / Laravel 13 PHP >= 8.4 talab qiladi"
add-apt-repository -y ppa:ondrej/php
apt-get update -y
apt-get install -y \
  php${PHP_V}-fpm php${PHP_V}-cli php${PHP_V}-common php${PHP_V}-pgsql php${PHP_V}-redis \
  php${PHP_V}-mbstring php${PHP_V}-xml php${PHP_V}-curl php${PHP_V}-zip php${PHP_V}-bcmath \
  php${PHP_V}-intl php${PHP_V}-gd php${PHP_V}-gmp php${PHP_V}-opcache php${PHP_V}-readline

install -m 644 "${SCRIPT_DIR}/php/99-kitchens.ini" /etc/php/${PHP_V}/fpm/conf.d/99-kitchens.ini
install -m 644 "${SCRIPT_DIR}/php/99-kitchens-cli.ini" /etc/php/${PHP_V}/cli/conf.d/99-kitchens.ini

echo "==> Composer"
if ! command -v composer >/dev/null; then
  curl -fsSL https://getcomposer.org/installer -o /tmp/composer-setup.php
  php /tmp/composer-setup.php --install-dir=/usr/local/bin --filename=composer
  rm -f /tmp/composer-setup.php
fi

echo "==> Nginx"
apt-get install -y nginx
rm -f /etc/nginx/sites-enabled/default

echo "==> PostgreSQL 16"
apt-get install -y postgresql postgresql-contrib
PG_CONF_DIR="$(ls -d /etc/postgresql/*/main | tail -1)"
mkdir -p "${PG_CONF_DIR}/conf.d"
install -m 644 "${SCRIPT_DIR}/config/postgresql-kitchens.conf" "${PG_CONF_DIR}/conf.d/kitchens.conf"
systemctl restart postgresql

echo "==> Redis"
apt-get install -y redis-server
install -m 644 "${SCRIPT_DIR}/config/redis-kitchens.conf" /etc/redis/kitchens.conf
grep -q '^include /etc/redis/kitchens.conf' /etc/redis/redis.conf || \
  echo 'include /etc/redis/kitchens.conf' >> /etc/redis/redis.conf
systemctl restart redis-server

echo "==> Node.js 22 (frontend build uchun)"
if ! command -v node >/dev/null || [[ "$(node -v | cut -d. -f1)" != "v22" ]]; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi

echo "==> Certbot (Let's Encrypt)"
apt-get install -y certbot python3-certbot-nginx

echo "==> Deploy foydalanuvchisi: ${DEPLOY_USER}"
if ! id "${DEPLOY_USER}" >/dev/null 2>&1; then
  adduser --disabled-password --gecos "" "${DEPLOY_USER}"
fi
usermod -aG www-data "${DEPLOY_USER}"
# root'dagi SSH kalitini deploy'ga ham beramiz (parol bilan kirish kerak bo'lmasin)
if [[ -f /root/.ssh/authorized_keys ]]; then
  install -d -m 700 -o "${DEPLOY_USER}" -g "${DEPLOY_USER}" /home/${DEPLOY_USER}/.ssh
  cp -n /root/.ssh/authorized_keys /home/${DEPLOY_USER}/.ssh/authorized_keys || true
  chown "${DEPLOY_USER}:${DEPLOY_USER}" /home/${DEPLOY_USER}/.ssh/authorized_keys
  chmod 600 /home/${DEPLOY_USER}/.ssh/authorized_keys
fi
# deploy.sh faqat shu xizmatlarni parolsiz qayta yuklay oladi
cat > /etc/sudoers.d/kitchens-deploy <<EOF
${DEPLOY_USER} ALL=(root) NOPASSWD: /usr/bin/systemctl reload php${PHP_V}-fpm, /usr/bin/systemctl restart kitchens-queue, /usr/bin/systemctl restart kitchens-reverb, /usr/bin/systemctl reload nginx
EOF
chmod 440 /etc/sudoers.d/kitchens-deploy
visudo -cf /etc/sudoers.d/kitchens-deploy

install -d -o "${DEPLOY_USER}" -g www-data -m 2775 /var/www/kitchens

echo "==> PHP-FPM pool: kitchens (/run/php/kitchens.sock)"
install -m 644 "${SCRIPT_DIR}/php/kitchens-pool.conf" /etc/php/${PHP_V}/fpm/pool.d/kitchens.conf
# standart "www" pool keraksiz — xotirani tejaymiz
[[ -f /etc/php/${PHP_V}/fpm/pool.d/www.conf ]] && mv /etc/php/${PHP_V}/fpm/pool.d/www.conf /etc/php/${PHP_V}/fpm/pool.d/www.conf.disabled
php-fpm${PHP_V} -t
systemctl restart php${PHP_V}-fpm
install -d -o "${DEPLOY_USER}" -g "${DEPLOY_USER}" -m 750 /var/backups/kitchens

echo "==> Firewall (UFW): faqat SSH, HTTP, HTTPS"
ufw allow OpenSSH
ufw allow 'Nginx Full'
ufw --force enable

echo "==> fail2ban (SSH himoyasi)"
systemctl enable --now fail2ban

systemctl enable --now php${PHP_V}-fpm nginx postgresql redis-server cron

echo
echo "Tayyor. Keyingi qadam: 02-database.sh (root), so'ng deploy foydalanuvchisi bilan 03-app.sh."
php -v | head -1; node -v; psql --version; redis-server --version | cut -d' ' -f1-3; nginx -v
