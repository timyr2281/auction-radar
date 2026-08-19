# Розгортання на Vercel

Три сервіси, усі безкоштовні: **Neon** (база), **Vercel** (бот і мініапка),
**cron-job.org** (запускає перевірку аукціонів).

Разом ~20 хвилин. Постійна адреса, бот працює без твого ноутбука.

---

## 1. База даних — Neon

1. [neon.tech](https://neon.tech) → зареєструватись через Google
2. **Create project** → регіон **Europe (Frankfurt)** → Create
3. На головній знайди **Connection string**, режим **Pooled connection**
4. Скопіюй рядок цілком — виглядає так:

```
postgresql://neondb_owner:npg_XXXX@ep-cool-frost-123456-pooler.eu-central-1.aws.neon.tech/neondb?sslmode=require
```

> Бери саме **Pooled**. Звичайне з'єднання не переживає десятки
> одночасних коротких викликів, якими живе serverless.

---

## 2. Код — на GitHub

Vercel деплоїть із репозиторію.

1. [github.com/new](https://github.com/new) → назва `auction-radar` →
   **Private** → Create
2. У Терміналі, з папки проєкту:

```bash
cd ~/Desktop/auctionbot
git init
git add .
git commit -m "Auction Radar"
git branch -M main
git remote add origin https://github.com/ТВІЙ_ЛОГІН/auction-radar.git
git push -u origin main
```

Файл `.env` у репозиторій **не потрапить** — він у `.gitignore`, і це
правильно: токен бота не має лежати на GitHub.

---

## 3. Vercel

1. [vercel.com](https://vercel.com) → Sign up with GitHub
2. **Add New → Project** → обери `auction-radar` → **Import**
3. Нічого не налаштовуй, одразу **Environment Variables** — додай усе з
   `.env.vercel.example`. Мінімум:

| Змінна | Значення |
|---|---|
| `BOT_TOKEN` | від @BotFather |
| `DATABASE_URL` | рядок з Neon (крок 1) |
| `WEBHOOK_SECRET` | випадкові 32 символи |
| `CRON_KEY` | інші випадкові 32 символи |
| `PROVIDERS` | `mock`, поки немає ключа до даних |
| `ADMIN_IDS` | твій Telegram ID (`/id` у боті) |

4. **Deploy**. Через хвилину отримаєш адресу виду
   `https://auction-radar.vercel.app`

---

## 4. Увімкнути бота

Відкрий у браузері **один раз**:

```
https://ТВОЯ-АДРЕСА.vercel.app/api/admin/setup?key=ТВІЙ_CRON_KEY
```

Ця сторінка реєструє вебхук Telegram, ставить команди й кнопку мініапки.
У відповідь прийде JSON зі списком адрес для наступного кроку.

Перевірка, що все живе:

```
https://ТВОЯ-АДРЕСА.vercel.app/healthz
```

Має бути `"db": "postgres"` і `"mode": "serverless"`.

---

## 5. Перевірка аукціонів — cron-job.org

Vercel на безкоштовному тарифі вміє запускати задачі **лише раз на добу**.
Тому розклад тримає зовнішній сервіс.

1. [cron-job.org](https://cron-job.org) → реєстрація
2. **Create cronjob** для кожного рядка:

| Що | Адреса | Розклад |
|---|---|---|
| Пошук лотів | `/api/cron/poll?key=CRON_KEY` | кожні 10 хв |
| Нагадування | `/api/cron/reminders?key=CRON_KEY` | кожні 15 хв |
| Дайджест | `/api/cron/digest?key=CRON_KEY` | щодня 09:00 |
| Тарифи | `/api/cron/billing?key=CRON_KEY` | щодня 10:00 |

Адреса повна: `https://ТВОЯ-АДРЕСА.vercel.app/api/cron/poll?key=...`

---

## Готово

Відкрий бота в Telegram → `/start`. Кнопка **Застосунок** веде на
мініапку за постійною адресою.

---

## Що варто знати про цей режим

**Холодний старт.** Якщо боту довго не писали, перше повідомлення
обробляється на 1-3 секунди довше — функція прокидається. Далі швидко.

**Ліміт 60 секунд на виклик.** Тому за один прогін крона надсилається не
більше `CRON_MAX_SENDS` повідомлень (за замовчуванням 25). Решта піде
наступним прогоном — нічого не губиться, лоти не позначаються як
показані, поки їх справді не надіслали.

**Neon засинає** без активності на безкоштовному тарифі й прокидається
за секунду-дві. Оскільки крон стукає кожні 10 хвилин, на практиці база
не встигає заснути.

**Ліміти безкоштовного Vercel** — 100 ГБ трафіку на місяць. Для бота це
недосяжно багато.

---

## Локальний запуск нікуди не подівся

`START-HERE.command` працює як раніше: SQLite замість Postgres, polling
замість вебхука, вбудований планувальник замість крона. Зручно правити
й перевіряти зміни, не чіпаючи бойову версію.

Перевірити все разом, включно з Postgres-режимом:

```bash
python tests/run_all.py
```
