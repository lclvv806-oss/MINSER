#!/usr/bin/env bash
# =============================================================
#  Установщик Minecraft Server Manager для Termux
#  Одной командой:
#  curl -fsSL https://raw.githubusercontent.com/lclvv806-oss/MINSER/main/install.sh | bash
# =============================================================
set -euo pipefail

# ---------- НАСТРОЙКИ: замените на свои перед загрузкой на GitHub ----------
REPO_USER="lclvv806-oss"           # <- ваш логин GitHub
REPO_NAME="MINSER"                 # <- название репозитория
BRANCH="main"                       # <- ветка (main/master)
# -------------------------------------------------------------------------

RAW="https://raw.githubusercontent.com/${REPO_USER}/${REPO_NAME}/${BRANCH}"
BASE_DIR="${HOME}/mcserver"
MGR="${BASE_DIR}/mcserver.sh"
TUN_MGR="${BASE_DIR}/tunnel.sh"

say()  { echo -e "$*"; }
ok()   { echo -e "\033[0;32m  ✓ $*\033[0m"; }
warn() { echo -e "\033[1;33m  ! $*\033[0m"; }
err()  { echo -e "\033[0;31m  ✗ $*\033[0m"; }

say "\033[0;36m==========================================\033[0m"
say "\033[1m  Minecraft Server Manager — установка\033[0m"
say "\033[0;36m==========================================\033[0m"
echo

# ---------- 1. Менеджер пакетов ----------
if command -v pkg >/dev/null 2>&1; then
  PM="pkg"
  ok "Termux обнаружен (pkg)"
elif command -v apt-get >/dev/null 2>&1; then
  PM="apt-get"
  warn "Похоже, это не Termux. Пробуем apt-get — без гарантий."
else
  err "Не найден pkg/apt-get. Скрипт рассчитан на Termux."
  exit 1
fi

# ---------- 2. Зависимости ----------
say ""
say "Устанавливаю зависимости: curl, wget, jq, openjdk-17 ..."
if [ "$PM" = "pkg" ]; then
  pkg update -y >/dev/null 2>&1 || true
  pkg install -y curl wget jq openjdk-17 >/dev/null 2>&1 || {
    err "Не удалось поставить пакеты через pkg"; exit 1;
  }
  # Java 21 нужна для Minecraft 1.20.5+; если нет — просто пропускаем
  pkg install -y openjdk-21 >/dev/null 2>&1 || \
    warn "openjdk-21 недоступен — версии 1.20.5+ могут не запуститься"
else
  apt-get update -y >/dev/null 2>&1 || true
  DEBIAN_FRONTEND=noninteractive apt-get install -y curl wget jq openjdk-17-jre-headless >/dev/null 2>&1 || \
    warn "Проверьте установку Java вручную"
fi
ok "Зависимости готовы"

# ---------- 3. Достаём менеджер ----------
mkdir -p "$BASE_DIR"

SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ]; then
  SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)
fi

GOT_MAIN=0; GOT_TUN=0
if [ -n "$SCRIPT_DIR" ] && [ -f "${SCRIPT_DIR}/mcserver.sh" ]; then
  cp -f "${SCRIPT_DIR}/mcserver.sh" "$MGR"
  ok "Менеджер скопирован из локального репозитория"
  GOT_MAIN=1
  if [ -f "${SCRIPT_DIR}/tunnel.sh" ]; then
    cp -f "${SCRIPT_DIR}/tunnel.sh" "$TUN_MGR"
    GOT_TUN=1
    ok "Модуль туннелей скопирован"
  fi
else
  say "Скачиваю файлы с GitHub: ${RAW}/..."
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --max-time 60 -o "$MGR" "${RAW}/mcserver.sh" && GOT_MAIN=1 || true
    curl -fsSL --retry 3 --max-time 60 -o "$TUN_MGR" "${RAW}/tunnel.sh" && GOT_TUN=1 || true
    [ "$GOT_MAIN" -eq 1 ] && ok "Менеджер скачан с GitHub" || true
    [ "$GOT_TUN" -eq 1 ] && ok "Модуль туннелей скачан" || true
  fi
fi

if [ "$GOT_MAIN" -eq 0 ]; then
  err "Не удалось получить mcserver.sh."
  warn "Если вы запустили install.sh из GitHub — откройте его и замените"
  warn "REPO_USER и REPO_NAME вверху файла на свои, затем запустите заново."
  exit 1
fi
[ "$GOT_TUN" -eq 0 ] && warn "tunnel.sh не получен — пункт «Туннель» не будет работать" || true

chmod +x "$MGR"
[ "$GOT_TUN" -eq 1 ] && chmod +x "$TUN_MGR" || true

# ---------- 4. Команда mcserver ----------
BIN_DIR="${PREFIX:-}/bin"
if [ -n "${PREFIX:-}" ] && [ -d "$BIN_DIR" ] && [ -w "$BIN_DIR" ]; then
  cat > "${BIN_DIR}/mcserver" <<EOF
#!/usr/bin/env bash
exec bash "${MGR}" "\$@"
EOF
  chmod +x "${BIN_DIR}/mcserver"
  ok "Команда 'mcserver' доступна из любого места"
else
  warn "Не смог создать команду 'mcserver'. Запускайте: bash ${MGR}"
fi

# ---------- 5. Готово ----------
say ""
say "\033[0;32m==========================================\033[0m"
say "\033[1m  Установка завершена!\033[0m"
say "\033[0;32m==========================================\033[0m"
say " Папка сервера: ${BASE_DIR}"
say " Запуск меню:   mcserver  (или bash ${MGR})"
say ""
say "Дальше: пункт 1 «Установить / сменить ядро» → выбрать ядро и версию."
say ""
read -r -p "Запустить меню сейчас? (Y/n): " ans || ans="Y"
if [[ ! "$ans" =~ ^[Nn]$ ]]; then
  exec bash "$MGR"
fi
