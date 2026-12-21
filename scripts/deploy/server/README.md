# Kitchens.uz — serverga o'rnatish (Docker'siz)

Server: **2 CPU / 4 GB RAM / 60 GB SSD**, **Ubuntu 24.04 LTS** (boshqa OS bo'lsa ayting — skriptlar moslashtiriladi).
Hammasi bitta serverda, to'g'ridan-to'g'ri o'rnatiladi:

| Qism | Nima | Qayerda |
|------|------|---------|
| Web | Nginx 1.24 + Let's Encrypt SSL | :80, :443 |
| PHP | PHP 8.4-FPM (ondrej PPA), pool `kitchens` | `/run/php/kitchens.sock` |
| Baza | PostgreSQL 16 | faqat `127.0.0.1:5432` |
| Kesh/navbat | Redis 7 | faqat `127.0.0.1:6379` |
| WebSocket | Laravel Reverb (systemd `kitchens-reverb`) | `127.0.0.1:8080`, tashqaridan `wss://DOMEN/app/` |
| Navbat | `queue:work redis` (systemd `kitchens-queue`) | — |
| Scheduler | cron, har daqiqa `schedule:run` | `/etc/cron.d/kitchens` |
| Kod | `/var/www/kitchens` (repo), SPA: `frontend/dist` | foydalanuvchi `deploy` |
| Zaxira | har kuni 03:00, 14 kun saqlanadi | `/var/backups/kitchens` |

Bitta domen hammasini xizmat qiladi: `https://DOMEN/` (landing, Laravel), `/login` va boshqa sahifalar (SPA),
`/api/*` (API), `/app/*` (Reverb WebSocket). Desktop ilova ham shu domenga ulanadi (`DEFAULT_SERVER`).

> **Xavfsizlik:** parollar, SSH kalitlari va `.env` ichidagi qiymatlarni chatga yubormang.
> Skriptlar barcha parollarni serverning o'zida avtomatik yaratadi.

---

## 0. Oldindan

1. **DNS:** domen provayderida `A` yozuvlari: `DOMEN → server IP` va `www.DOMEN → server IP`.
   Tekshirish: `dig +short DOMEN` server IP'ni ko'rsatishi kerak (tarqalishi 5 daqiqadan bir necha soatgacha).
2. **SSH kalit bilan kirish.** Mac'dagi `~/.ssh/config` da `kitchens` alias (foydalanuvchi `administrator`,
   provayder porti) sozlangan: `ssh kitchens` parolsiz kirishi kerak. Root buyruqlari `sudo` bilan bajariladi.

## 1. Skriptlarni serverga ko'chirish

Repo private bo'lgani uchun avval skriptlarni kompyuteringizdan yuboramiz (Mac'da, repo papkasida):
```bash
scp -r scripts/deploy/server kitchens:~/kitchens-server
```

## 2. Tizimni tayyorlash (sudo)

```bash
ssh kitchens
sudo bash ~/kitchens-server/01-bootstrap.sh      # ~5-10 daqiqa
sudo bash ~/kitchens-server/02-database.sh
sudo cp -r ~/kitchens-server /home/deploy/ && sudo chown -R deploy:deploy /home/deploy/kitchens-server
```
`01` swap (2 GB), `deploy` foydalanuvchisi, UFW (faqat 22/80/443), fail2ban, PHP 8.4, Composer, Nginx,
PostgreSQL, Redis, Node.js 22 va Certbot'ni o'rnatadi. `02` baza va foydalanuvchini tasodifiy parol bilan yaratadi.

**SSH:** serverga faqat admin foydalanuvchi (masalan `administrator`, Mac'da `ssh kitchens` alias) kalit bilan kiradi.
`deploy` foydalanuvchisiga SSH orqali kirilmaydi — undan `sudo -iu deploy` bilan foydalaniladi.
Agar `sshd_config` da `AllowUsers` bo'lsa, `deploy` ni unga qo'shmang.

## 3. GitHub deploy kaliti

Server repodan kod tortishi uchun (faqat o'qish huquqi):
```bash
sudo -iu deploy
ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519 -C "kitchens-server-deploy"
cat ~/.ssh/id_ed25519.pub
ssh-keyscan github.com >> ~/.ssh/known_hosts
```
Chiqqan `ssh-ed25519 ...` qatorini GitHub → **kitchens_back → Settings → Deploy keys → Add deploy key** ga qo'ying
("Allow write access" belgilanMASIN). Tekshirish: `ssh -T git@github.com` → "successfully authenticated".

## 4. Ilovani o'rnatish (deploy)

```bash
DOMAIN=kitchens.uz bash ~/kitchens-server/03-app.sh
```
Bu: repo'ni `/var/www/kitchens` ga klonlaydi, `backend/.env` ni yaratadi (baza paroli, Reverb kalitlari avtomatik),
`composer install --no-dev`, `key:generate`, migratsiya, seed (tariflar + super admin), frontend build.

Oxirida **super admin paroli bir marta ekranga chiqadi** — darhol parol menejeriga saqlang.

## 5. Nginx, SSL va xizmatlar (root)

```bash
exit   # deploy'dan chiqish
sudo DOMAIN=kitchens.uz EMAIL=sizning@pochta.uz bash /var/www/kitchens/scripts/deploy/server/04-services.sh
```
Sertifikat olinadi (avtomatik yangilanadi), Nginx sozlanadi, `kitchens-queue` va `kitchens-reverb` ishga tushadi,
cron (scheduler + backup), logrotate va journald chegarasi o'rnatiladi. `www` uchun DNS yozuvi bo'lmasa: `WITH_WWW=0`.

### 5b. Cloudflare Tunnel (server provayder NAT ortida bo'lsa)

80/443 portlari serverga yo'naltirilmagan bo'lsa (masalan, faqat SSH porti forward qilingan),
domen Cloudflare'da bo'lsa, tunnel ishlatiladi: server Cloudflare'ga o'zi ulanadi, kiruvchi port kerak emas.

1. Cloudflare → **Zero Trust → Networks → Tunnels → Create a tunnel → Cloudflared**, nom: `kitchens`.
2. **Debian, 64-bit** ni tanlang. Panel ko'rsatgan buyruqlarni (ichida **token** bor — bu sir, chatga yubormang)
   serverda o'zingiz ishga tushiring: `ssh -t kitchens`, so'ng buyruqlar oldiga `sudo`.
   Tekshirish: `systemctl status cloudflared` → active, panelda tunnel **HEALTHY**.
3. **Public Hostname** qo'shing: `kitchens.uz` → `HTTP` → `127.0.0.1:80`; xuddi shunday `www.kitchens.uz`.
   Agar shu nomga eski A/CNAME yozuv bo'lsa, avval DNS bo'limida o'chiring.
4. Nginx va xizmatlar (certbot va EMAIL kerak emas, SSL'ni Cloudflare beradi):
   ```bash
   sudo DOMAIN=kitchens.uz TUNNEL=1 bash /var/www/kitchens/scripts/deploy/server/04-services.sh
   ```
   Nginx faqat `127.0.0.1:80` da tinglaydi (`nginx/kitchens-tunnel.conf`), haqiqiy mijoz IP'si
   `CF-Connecting-IP` sarlavhasidan olinadi. WebSocket (`/app/`) tunnel orqali ishlaydi.
   Tunnel ishlagach, UFW'dagi 80/443 qoidalarini yopib qo'yish ham mumkin (`ufw delete allow 'Nginx Full'`).

## 6. Tekshirish

```bash
curl -I https://kitchens.uz/up                       # 200
systemctl status kitchens-queue kitchens-reverb      # active (running)
sudo -iu deploy php /var/www/kitchens/backend/artisan about
```
Brauzerda: `https://kitchens.uz/login` → super admin bilan kirish → kompaniya yaratish → Oshxona (KDS)
sahifasida DevTools → Network → WS: `wss://kitchens.uz/app/...` ulanishi **101** bo'lishi kerak.

Keyin `backend/.env` ga qo'lda: `TELEGRAM_STAFF_BOT_TOKEN`, `TELEGRAM_STAFF_BOT_USERNAME`, SEO qiymatlari
(`../SEO.md`). O'zgartirgandan keyin: `bash /var/www/kitchens/scripts/deploy/server/deploy.sh`.
Restoran botlari: `php artisan telegram:setup <slug>`.

---

## Yangilash (har safar yangi kod chiqqanda)

```bash
ssh kitchens
sudo -iu deploy bash /var/www/kitchens/scripts/deploy/server/deploy.sh
```
`git pull` → `composer install` → `migrate --force` → kesh → frontend build (faqat `frontend/` o'zgargan bo'lsa,
eski chunk'lar saqlanadi) → PHP-FPM reload, queue va Reverb restart → `/up` tekshiruvi.

**Orqaga qaytish:** skript oxirida ko'rsatilgan buyruq: `REF=<oldingi-commit> bash .../deploy.sh`
(migratsiyalarni orqaga qaytarmaydi — kerak bo'lsa `php artisan migrate:rollback --step=1`).

## Zaxira va tiklash

- Har kuni 03:00: `db-*.sql.gz` (pg_dump), `media-*.tar.gz` (rasmlar), `env-*` → `/var/backups/kitchens`, 14 kun.
- Qo'lda: `bash /var/www/kitchens/scripts/deploy/server/backup.sh`
- Tiklash: `backup.sh` boshidagi izohga qarang.
- **Serverdan tashqariga nusxa (tavsiya):** zaxira shu diskda turadi. Kompyuteringizdan vaqti-vaqti bilan:
  `rsync -avz --rsync-path="sudo rsync" kitchens:/var/backups/kitchens/ ~/kitchens-backups/`
  yoki provayderning snapshot/backup xizmatini yoqing. (S3/Backblaze'ga avtomatik yuborishni keyin qo'shish mumkin.)

## Loglar

| Nima | Qayerda |
|------|---------|
| Laravel | `/var/www/kitchens/backend/storage/logs/laravel-YYYY-MM-DD.log` (14 kun) |
| Queue / Reverb | `journalctl -u kitchens-queue -f`, `journalctl -u kitchens-reverb -f` |
| Nginx | `/var/log/nginx/kitchens.{access,error}.log` |
| PHP-FPM | `/var/log/php8.4-fpm-kitchens-{error,slow}.log` |
| PostgreSQL | `/var/log/postgresql/` (0.5 s dan sekin so'rovlar) |

## Resurslar (4 GB RAM taqsimoti)

PostgreSQL `shared_buffers=768MB`, PHP-FPM 16 worker gacha (~1 GB), Redis 256 MB, Reverb + queue ~150 MB,
qolgani OS kesh uchun; 2 GB swap — frontend build va keskin yuklama uchun zaxira.
Sozlamalar: `config/postgresql-kitchens.conf`, `php/kitchens-pool.conf`, `config/redis-kitchens.conf`.

## Fayllar

```
01-bootstrap.sh        root: paketlar, swap, firewall, deploy foydalanuvchisi
02-database.sh         root: PostgreSQL baza + foydalanuvchi
03-app.sh              deploy: klon, .env, composer, migrate, seed, frontend build
04-services.sh         root: nginx + SSL, systemd, cron, logrotate
deploy.sh              deploy: yangilash
backup.sh              deploy (cron): zaxira
nginx/                 kitchens.conf (HTTPS), kitchens-http.conf (sertifikatgacha), snippetlar
php/                   php.ini qo'shimchalari, FPM pool
systemd/               kitchens-queue.service, kitchens-reverb.service
config/                .env shabloni, PostgreSQL, Redis, cron, logrotate, journald
```
