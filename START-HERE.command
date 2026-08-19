#!/bin/bash
# Один файл робить усе: ставить залежності, піднімає https-адресу
# для мініапки і запускає бота. Подвійний клік — і працює.
cd "$(dirname "$0")" || exit 1

echo "── Auction Radar ───────────────────────────────────"

# ── 1. Python ───────────────────────────────────────────────────────
PY=""
for c in python3.13 python3.12 python3.11 python3.14 python3; do
  if command -v "$c" >/dev/null 2>&1; then PY="$c"; break; fi
done
if [ -z "$PY" ]; then
  echo "❌ Python 3 не знайдено. Постав його: https://www.python.org/downloads/"
  read -r -p "Enter щоб закрити."; exit 1
fi

# ── 2. Оточення ─────────────────────────────────────────────────────
NEED=1
if [ -x ".venv/bin/python" ] && \
   ./.venv/bin/python -c "import aiogram, aiosqlite, aiohttp, apscheduler" >/dev/null 2>&1; then
  NEED=0
fi
if [ "$NEED" = "1" ]; then
  echo "Готую оточення (перший раз ~1 хв)…"
  rm -rf .venv
  "$PY" -m venv .venv || { echo "❌ Не вдалось створити venv"; read -r; exit 1; }
  ./.venv/bin/python -m pip install --quiet --upgrade pip
  if ! ./.venv/bin/pip install --quiet --only-binary=:all: -r requirements.txt; then
    ./.venv/bin/pip install -r requirements.txt || {
      echo "❌ Не вдалось встановити залежності."
      echo "   Найчастіша причина — надто свіжий Python. Постав 3.13 з python.org."
      read -r -p "Enter щоб закрити."; exit 1; }
  fi
  echo "✅ Залежності встановлено."
fi

if ! grep -q "^BOT_TOKEN=.\+" .env 2>/dev/null; then
  echo "❌ У файлі .env не заповнений BOT_TOKEN."
  read -r -p "Enter щоб закрити."; exit 1
fi

PORT=$(grep -E '^WEBAPP_PORT=' .env 2>/dev/null | cut -d= -f2 | tr -d ' ')
PORT=${PORT:-8080}

# ── 3. Тунель для мініапки ──────────────────────────────────────────
# Telegram відкриває мініапки тільки за https, тому локального
# 127.0.0.1 йому мало. cloudflared дає безкоштовну https-адресу.
TUNNEL_PID=""
cleanup() { [ -n "$TUNNEL_PID" ] && kill "$TUNNEL_PID" 2>/dev/null; }
trap cleanup EXIT INT TERM

if ! command -v cloudflared >/dev/null 2>&1 && command -v brew >/dev/null 2>&1; then
  echo
  echo "Ставлю cloudflared — це потрібно один раз, щоб працювала мініапка."
  echo "Зазвичай 1-3 хвилини. Нижче буде видно, що саме качається."
  echo "Не хочеш чекати — Ctrl+C, бот запуститься без мініапки."
  echo "───────────────────────────────────────────────────"
  # Вивід НЕ ховаємо: мовчазне очікування виглядає як зависання.
  # HOMEBREW_NO_AUTO_UPDATE прибирає найдовшу частину — оновлення самого brew.
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install cloudflared || {
    echo "⚠️  Не вдалось поставити cloudflared — працюю без мініапки."
  }
  echo "───────────────────────────────────────────────────"
fi

# Пробуємо кількох провайдерів по черзі: якщо мережа ріже одного,
# спрацює інший. Cloudflare у деяких провайдерів недоступний.
URL=""
LOG=$(mktemp)

try_cloudflared() {
  command -v cloudflared >/dev/null 2>&1 || return 1
  echo "▸ Пробую Cloudflare…"
  cloudflared tunnel --url "http://127.0.0.1:$PORT" --no-autoupdate \
    --edge-ip-version 4 2>&1 | tee -a "$LOG" &
  TUNNEL_PID=$!
  for _ in $(seq 1 45); do
    sleep 1
    URL=$(grep -Eo 'https://[a-z0-9][a-z0-9-]*\.trycloudflare\.com' "$LOG" \
          | grep -Ev '^https://(api|update|region[0-9]*|argotunnel|www)\.' | head -1)
    [ -n "$URL" ] && return 0
    grep -q 'failed to request quick Tunnel' "$LOG" && break
  done
  kill $TUNNEL_PID 2>/dev/null; TUNNEL_PID=""
  echo "  ✗ Cloudflare недоступний з цієї мережі."
  return 1
}

try_pinggy() {
  command -v ssh >/dev/null 2>&1 || return 1
  echo "▸ Пробую Pinggy (через ssh на порт 443)…"
  ssh -p 443 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -o ServerAliveInterval=30 -o ConnectTimeout=20 \
      -R0:localhost:"$PORT" a.pinggy.io 2>&1 | tee -a "$LOG" &
  TUNNEL_PID=$!
  for _ in $(seq 1 40); do
    sleep 1
    URL=$(grep -Eo 'https://[a-z0-9.-]+\.pinggy\.link' "$LOG" | head -1)
    [ -n "$URL" ] && return 0
  done
  kill $TUNNEL_PID 2>/dev/null; TUNNEL_PID=""
  echo "  ✗ Pinggy не відповів."
  return 1
}

try_serveo() {
  command -v ssh >/dev/null 2>&1 || return 1
  echo "▸ Пробую Serveo…"
  ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -o ConnectTimeout=20 -R 80:localhost:"$PORT" serveo.net 2>&1 | tee -a "$LOG" &
  TUNNEL_PID=$!
  for _ in $(seq 1 30); do
    sleep 1
    URL=$(grep -Eo 'https://[a-z0-9-]+\.serveo\.net' "$LOG" | head -1)
    [ -n "$URL" ] && return 0
  done
  kill $TUNNEL_PID 2>/dev/null; TUNNEL_PID=""
  echo "  ✗ Serveo не відповів."
  return 1
}

if ! command -v cloudflared >/dev/null 2>&1 && command -v brew >/dev/null 2>&1; then
  echo
  echo "Ставлю cloudflared (одноразово, 1-3 хв)…"
  HOMEBREW_NO_AUTO_UPDATE=1 brew install cloudflared || true
fi

echo
echo "Піднімаю адресу для мініапки:"
echo "───────────────────────────────────────────────────"
# Порядок не випадковий: безкоштовний Pinggy показує власну сторінку-
# заставку перед сайтом, і Telegram вантажить саме її замість мініапки.
# Тому він останній — тільки як «хоч щось».
try_cloudflared || try_serveo || try_pinggy || true
echo "───────────────────────────────────────────────────"

if [ -z "$URL" ]; then
  echo
  echo "Жоден тунель не піднявся. Найчастіше це блокування у мережі —"
  echo "спробуй увімкнути або вимкнути VPN і запустити знову."
  echo
  echo "Якщо адреса все ж видно у виводі вище — встав її сюди."
  echo "Просто Enter — запущу без мініапки (бот працюватиме як завжди):"
  read -r -t 180 MANUAL
  case "$MANUAL" in
    https://*) URL="${MANUAL%% *}" ;;
  esac
fi

case "$URL" in
  *pinggy*)
    echo
    echo "⚠️  Піднявся тільки Pinggy. Він показує власну сторінку-заставку,"
    echo "    і Telegram, найімовірніше, покаже саме її замість застосунку."
    echo "    Бот і сповіщення в чаті працюватимуть нормально."
    ;;
esac

if [ -n "$URL" ]; then
  export WEBAPP_URL="$URL"
  echo "✅ Мініапка: $URL"
  (
    sleep 15
    CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$URL/healthz" 2>/dev/null)
    if [ "$CODE" = "200" ]; then
      echo ">>> ✅ Мініапка відповідає. Відкривай кнопку в боті."
    else
      echo ">>> ⚠️  Мініапка не відповідає (код $CODE). Ctrl+C і запусти ще раз."
    fi
  ) &
else
  echo "⚠️  Працюю без мініапки — бот і сповіщення в чаті працюють як зазвичай."
fi

echo "────────────────────────────────────────────────────"
echo "Запускаю. Це вікно не закривай. Зупинити: Ctrl+C"
echo "────────────────────────────────────────────────────"
./.venv/bin/python -m bot.main
echo
read -r -p "Зупинено. Enter щоб закрити."
