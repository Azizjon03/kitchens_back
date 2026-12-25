#!/usr/bin/env bash
# Kitchens.uz — Nginx + SSL (Let's Encrypt) + systemd xizmatlari + cron + log aylantirish.
# Root bilan, 03-app.sh dan KEYIN:
#   sudo DOMAIN=kitchens.uz EMAIL=siz@example.com bash /var/www/kitchens/scripts/deploy/server/04-services.sh
#   Cloudflare Tunnel: sudo DOMAIN=kitchens.uz TUNNEL=1 bash .../04-services.sh
# Talab: domen A-yozuvi (va www) shu server IP manziliga ko'rsatgan bo'lsin.
set -euo pipefail
if [[ $EUID -ne 0 ]]; then echo "Root sifatida ishga tushiring (sudo)."; exit 1; fi

DOMAIN="${DOMAIN:?DOMAIN=... bering}"
TUNNEL="${TUNNEL:-0}"     # Cloudflare Tunnel: TUNNEL=1 (SSL'ni Cloudflare beradi, EMAIL kerak emas)
if [[ "${TUNNEL}" != "1" ]]; then
  EMAIL="${EMAIL:?EMAIL=... bering - sertifikat ogohlantirishlari uchun}"
fi
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WITH_WWW="${WITH_WWW:-1}"   # www.DOMAIN uchun DNS yozuvi bo'lmasa: WITH_WWW=0

echo "==> Nginx snippetlar"
install -m 644 "${SCRIPT_DIR}/nginx/kitchens-headers.conf" /etc/nginx/snippets/kitchens-headers.conf
install -m 644 "${SCRIPT_DIR}/nginx/kitchens-ssl.conf" /etc/nginx/snippets/kitchens-ssl.conf
mkdir -p /var/www/letsencrypt

if [[ "${TUNNEL}" == "1" ]]; then
  echo "==> Nginx: Cloudflare Tunnel rejimi (faqat 127.0.0.1:80, certbot yo'q)"
  sed "s/__DOMAIN__/${DOMAIN}/g" "${SCRIPT_DIR}/nginx/kitchens-tunnel.conf" > /etc/nginx/sites-available/kitchens
  ln -sf /etc/nginx/sites-available/kitchens /etc/nginx/sites-enabled/kitchens
  # reload emas, restart: eski jarayon 0.0.0.0:80 ni band qilib turadi va 127.0.0.1:80 ga bind bo'lmaydi
  nginx -t && systemctl restart nginx
else
  CERT_ARGS=(-d "${DOMAIN}")
  [[ "${WITH_WWW}" == "1" ]] && CERT_ARGS+=(-d "www.${DOMAIN}")

  if [[ ! -f "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" ]]; then
    echo "==> Vaqtinchalik HTTP konfiguratsiya va sertifikat olish"
    sed "s/__DOMAIN__/${DOMAIN}/g" "${SCRIPT_DIR}/nginx/kitchens-http.conf" > /etc/nginx/sites-available/kitchens
    ln -sf /etc/nginx/sites-available/kitchens /etc/nginx/sites-enabled/kitchens
    nginx -t && systemctl reload nginx
    certbot certonly --webroot -w /var/www/letsencrypt "${CERT_ARGS[@]}" \
      --email "${EMAIL}" --agree-tos --no-eff-email --non-interactive
  fi

  echo "==> Asosiy Nginx konfiguratsiya (HTTPS)"
  sed "s/__DOMAIN__/${DOMAIN}/g" "${SCRIPT_DIR}/nginx/kitchens.conf" > /etc/nginx/sites-available/kitchens
  if [[ "${WITH_WWW}" != "1" ]]; then
    # www blokini olib tashlaymiz (sertifikatda www yo'q)
    python3 - "/etc/nginx/sites-available/kitchens" "${DOMAIN}" <<'PY'
import re, sys
p, d = sys.argv[1], sys.argv[2]
s = open(p).read()
s = re.sub(r'# www -> asosiy domen\nserver \{.*?\n\}\n', '', s, flags=re.S)
s = s.replace(f'server_name {d} www.{d};', f'server_name {d};')
open(p, 'w').write(s)
PY
  fi
  ln -sf /etc/nginx/sites-available/kitchens /etc/nginx/sites-enabled/kitchens
  nginx -t && systemctl reload nginx

  # Sertifikat yangilanganda nginx qayta yuklansin
  install -d /etc/letsencrypt/renewal-hooks/deploy
  cat > /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh <<'HOOK'
#!/bin/sh
systemctl reload nginx
HOOK
  chmod +x /etc/letsencrypt/renewal-hooks/deploy/reload-nginx.sh
fi

echo "==> systemd: queue worker va Reverb"
install -m 644 "${SCRIPT_DIR}/systemd/kitchens-queue.service" /etc/systemd/system/kitchens-queue.service
install -m 644 "${SCRIPT_DIR}/systemd/kitchens-reverb.service" /etc/systemd/system/kitchens-reverb.service
systemctl daemon-reload
systemctl enable --now kitchens-queue kitchens-reverb
systemctl restart kitchens-queue kitchens-reverb

echo "==> Cron (scheduler + kunlik backup)"
chmod +x "${SCRIPT_DIR}/backup.sh" "${SCRIPT_DIR}/deploy.sh"
install -m 644 "${SCRIPT_DIR}/config/kitchens.cron" /etc/cron.d/kitchens

echo "==> Log aylantirish va journald chegarasi"
install -m 644 "${SCRIPT_DIR}/config/logrotate-kitchens" /etc/logrotate.d/kitchens
install -d /etc/systemd/journald.conf.d
install -m 644 "${SCRIPT_DIR}/config/journald-kitchens.conf" /etc/systemd/journald.conf.d/kitchens.conf
systemctl restart systemd-journald

echo
echo "==> Tekshiruv"
systemctl --no-pager --lines=0 status kitchens-queue kitchens-reverb php8.4-fpm nginx postgresql redis-server | grep -E '●|Active:'
if [[ "${TUNNEL}" == "1" ]]; then
  curl -fsS -o /dev/null -w "lokal /up -> %{http_code}\n" -H "Host: ${DOMAIN}" http://127.0.0.1/up || echo "OGOHLANTIRISH: /up javob bermadi"
else
  curl -fsS -o /dev/null -w "https://${DOMAIN}/up -> %{http_code}\n" "https://${DOMAIN}/up" || echo "OGOHLANTIRISH: /up javob bermadi"
fi
echo "Tayyor: https://${DOMAIN}"
