# Production deploy

To'liq qo'llanma (Docker'siz, Ubuntu 24.04, bitta server): **[server/README.md](server/README.md)**.

Qisqacha: `01-bootstrap.sh` → `02-database.sh` → `03-app.sh` → `04-services.sh`, keyin har yangilanishda `deploy.sh`.
Queue worker, Reverb, scheduler (cron) va kunlik backup `04-services.sh` bilan o'rnatiladi.
SEO bo'yicha qo'shimcha qadamlar: [SEO.md](SEO.md).
