#!/usr/bin/env bash
# =============================================================
#  Minecraft Server Manager for Termux
#  Менеджер сервера Minecraft для Termux (Android)
# =============================================================
# Не редактируйте этот файл вручную — он ставится установщиком install.sh
# =============================================================

set -u

# ---------- Пути ----------
BASE_DIR="${HOME}/mcserver"
SERVER_DIR="${BASE_DIR}/server"
CFG_FILE="${BASE_DIR}/config.cfg"
PID_FILE="${BASE_DIR}/server.pid"
LOG_FILE="${BASE_DIR}/server.log"

# ---------- Цвета ----------
if [ -t 1 ]; then
  RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
  BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'
else
  RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''; BOLD=''; DIM=''; NC=''
fi

# ---------- Утилиты ----------
need() { command -v "$1" >/dev/null 2>&1; }

pause() {
  echo
  read -r -p "${DIM}Нажмите Enter для продолжения...${NC}" _ || true
}

line() { echo -e "${CYAN}------------------------------------------${NC}"; }

status_text() {
  if [ -f "$PID_FILE" ]; then
    local pid
    pid=$(cat "$PID_FILE" 2>/dev/null || echo "")
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      echo -e "${GREEN}ЗАПУЩЕН (PID ${pid})${NC}"
    else
      echo -e "${YELLOW}остановлен (есть старый pid-файл)${NC}"
    fi
  else
    echo -e "${DIM}не запущен${NC}"
  fi
}

# ---------- Конфиг ----------
load_cfg() {
  CORE=""; VERSION=""; JAR_NAME=""; JAVA_BIN=""
  RAM_MIN="512"; RAM_MAX="1024"
  [ -f "$CFG_FILE" ] && . "$CFG_FILE"
}

save_cfg() {
  mkdir -p "$BASE_DIR"
  cat > "$CFG_FILE" <<EOF
CORE="${CORE}"
VERSION="${VERSION}"
JAR_NAME="${JAR_NAME}"
JAVA_BIN="${JAVA_BIN}"
RAM_MIN="${RAM_MIN}"
RAM_MAX="${RAM_MAX}"
EOF
}

java_bin() {
  if [ -n "${JAVA_BIN:-}" ] && [ -x "$JAVA_BIN" ]; then
    echo "$JAVA_BIN"
  else
    echo "java"
  fi
}

java_info() {
  local j
  j=$(java_bin)
  if need "$j" || [ -x "$j" ]; then
    local v
    v=$("$j" -version 2>&1 | head -n 1 | tr -d '"')
    echo "${v:-неизвестно}"
  else
    echo "Java не найдена"
  fi
}

require_java_for_version() {
  local v="$1" major minor patch
  major=$(echo "$v" | grep -oE '^[0-9]+' | head -n1)
  major=${major:-0}
  # Новый схема нумерации (26.x и старше) = Java 21
  if [ "$major" -ge 20 ] 2>/dev/null; then
    echo "21 или новее"
    return
  fi
  minor=$(echo "$v" | cut -d. -f2)
  patch=$(echo "$v" | cut -d. -f3)
  minor=${minor:-0}; patch=${patch:-0}
  if [ "$minor" -gt 20 ] 2>/dev/null || { [ "$minor" -eq 20 ] && [ "$patch" -ge 5 ]; } 2>/dev/null; then
    echo "21 или новее"
  elif [ "$minor" -ge 18 ] 2>/dev/null; then
    echo "17 или новее"
  else
    echo "8+ (подойдёт 17)"
  fi
}

# =============================================================
#  Выбор ядра и версии
# =============================================================
CORE_NAMES=(
  "Paper — быстрое и стабильное (рекомендуется)"
  "Purpur — форк Paper с кучей настроек"
  "Fabric — для модов (Fabric API)"
  "Vanilla — оригинальный сервер Mojang"
  "Forge — для модов (бета)"
)
CORE_KEYS=(paper purpur fabric vanilla forge)

SEL_CORE=""
SEL_VERSION=""
VERSIONS=()

select_core() {
  echo
  echo -e "${BOLD}Выберите ядро сервера:${NC}"
  echo
  local i
  for i in "${!CORE_NAMES[@]}"; do
    echo -e "  ${GREEN}$((i+1)))${NC} ${CORE_NAMES[$i]}"
  done
  echo
  read -r -p "Ваш выбор [1-${#CORE_NAMES[@]}]: " c
  if [[ "$c" =~ ^[0-9]+$ ]] && [ "$c" -ge 1 ] && [ "$c" -le "${#CORE_NAMES[@]}" ]; then
    SEL_CORE="${CORE_KEYS[$((c-1))]}"
    return 0
  fi
  echo -e "${RED}Неверный выбор.${NC}"
  return 1
}

load_versions() {
  VERSIONS=()
  case "$SEL_CORE" in
    paper)
      # PaperMC v2 API закрыт (410) — используем Fill v3
      mapfile -t VERSIONS < <(curl -fsSL --max-time 25 \
        https://fill.papermc.io/v3/projects/paper \
        | jq -r '[.versions[][] | select(test("-(rc|pre|snapshot)"; "i") | not)][:30][]')
      ;;
    purpur)
      mapfile -t VERSIONS < <(curl -fsSL --max-time 25 \
        https://api.purpurmc.org/v2/purpur \
        | jq -r '.versions | reverse[]' | head -n 30)
      ;;
    vanilla)
      mapfile -t VERSIONS < <(curl -fsSL --max-time 25 \
        https://piston-meta.mojang.com/mc/game/version_manifest_v2.json \
        | jq -r '[.versions[] | select(.type=="release") | .id][:30][]')
      ;;
    fabric)
      mapfile -t VERSIONS < <(curl -fsSL --max-time 25 \
        https://meta.fabricmc.net/v2/versions/game \
        | jq -r '[.[] | select(.stable==true) | .version][:30][]')
      ;;
    forge)
      VERSIONS=(
        "1.20.1|47.2.0" "1.19.2|43.2.0" "1.18.2|40.2.6"
        "1.16.5|36.2.39" "1.15.2|31.2.56"
      )
      ;;
  esac
  # убираем пустые строки
  local cleaned=() v
  for v in "${VERSIONS[@]}"; do
    [ -n "$v" ] && cleaned+=("$v")
  done
  VERSIONS=("${cleaned[@]}")
}

select_version() {
  echo -e "${DIM}Получаю список версий...${NC}"
  load_versions
  if [ "${#VERSIONS[@]}" -eq 0 ]; then
    echo -e "${RED}Не удалось получить список версий. Проверьте интернет.${NC}"
    return 1
  fi
  echo
  echo -e "${BOLD}Выберите версию Minecraft (показаны последние ${#VERSIONS[@]}):${NC}"
  echo
  local i
  for i in "${!VERSIONS[@]}"; do
    local shown="${VERSIONS[$i]}"
    [ "$SEL_CORE" = "forge" ] && shown="${shown%%|*}"
    echo -e "  ${GREEN}$((i+1)))${NC} ${shown}"
  done
  echo -e "  ${YELLOW}0)${NC} Ввести версию вручную"
  echo
  read -r -p "Ваш выбор: " c
  if [[ "$c" =~ ^[0-9]+$ ]] && [ "$c" -ge 1 ] && [ "$c" -le "${#VERSIONS[@]}" ]; then
    SEL_VERSION="${VERSIONS[$((c-1))]}"
  elif [ "$c" = "0" ]; then
    read -r -p "Введите версию (например 1.21.1): " SEL_VERSION
    [ -z "$SEL_VERSION" ] && return 1
  else
    echo -e "${RED}Неверный выбор.${NC}"
    return 1
  fi
  echo -e "${DIM}Версия: ${SEL_VERSION} | Java: $(require_java_for_version "$SEL_VERSION")${NC}"
  return 0
}

# =============================================================
#  Скачивание ядра
# =============================================================
download_jar() {
  local v="$1" url="" fname="" tmp
  mkdir -p "$SERVER_DIR"
  cd "$SERVER_DIR"

  case "$SEL_CORE" in
    paper)
      local builds build
      builds=$(curl -fsSL --retry 3 --max-time 60 \
        "https://fill.papermc.io/v3/projects/paper/versions/${v}/builds") || return 1
      build=$(echo "$builds" | jq -r '.[0].id // empty')
      [ -z "$build" ] && { echo -e "${RED}Сборки Paper не найдены.${NC}"; return 1; }
      fname=$(echo "$builds" | jq -r '.[0].downloads["server:default"].name // empty')
      [ -z "$fname" ] && fname="paper-${v}-${build}.jar"
      # Fill v3 отдаёт прямую ссылку в downloads
      url=$(echo "$builds" | jq -r '.[0].downloads["server:default"].url // empty')
      if [ -z "$url" ]; then
        url="https://fill.papermc.io/v3/projects/paper/versions/${v}/builds/${build}/downloads/server:default"
      fi
      ;;
    purpur)
      url="https://api.purpurmc.org/v2/purpur/${v}/latest/download"
      ;;
    vanilla)
      local manifest vmeta
      manifest=$(curl -fsSL --retry 3 --max-time 60 \
        https://piston-meta.mojang.com/mc/game/version_manifest_v2.json) || return 1
      vmeta=$(echo "$manifest" | jq -r --arg v "$v" '.versions[] | select(.id==$v) | .url')
      if [ -z "$vmeta" ]; then
        echo -e "${RED}Версия ${v} не найдена у Mojang.${NC}"
        return 1
      fi
      url=$(curl -fsSL --max-time 60 "$vmeta" | jq -r '.downloads.server.url')
      ;;
    fabric)
      local loader installer
      loader=$(curl -fsSL --max-time 30 https://meta.fabricmc.net/v2/versions/loader | jq -r '.[0].version')
      installer=$(curl -fsSL --max-time 30 https://meta.fabricmc.net/v2/versions/installer | jq -r '.[0].version')
      [ -z "$loader" ] || [ -z "$installer" ] && { echo -e "${RED}Не удалось получить Fabric.${NC}"; return 1; }
      url="https://meta.fabricmc.net/v2/versions/loader/${v}/${loader}/${installer}/server/jar"
      ;;
    forge)
      local fv="${SEL_VERSION#*|}"
      local mc="${SEL_VERSION%%|*}"
      url="https://maven.minecraftforge.net/net/minecraftforge/forge/${mc}-${fv}/forge-${mc}-${fv}-installer.jar"
      ;;
  esac

  echo -e "${DIM}Скачиваю ${SEL_CORE} ${v} ...${NC}"
  if [ "$SEL_CORE" = "forge" ]; then
    rm -f forge-installer.jar
    curl -fsSL --retry 3 --max-time 300 -o forge-installer.jar "$url" || return 1
    echo -e "${DIM}Устанавливаю Forge (это займёт пару минут)...${NC}"
    "$(java_bin)" -jar forge-installer.jar --installServer >/dev/null 2>&1 || return 1
    rm -f forge-installer.jar
    JAR_NAME=$(ls -1 ./*.jar 2>/dev/null | grep -vi 'installer' | head -n1 | xargs -r basename)
    [ -z "$JAR_NAME" ] && { echo -e "${RED}Forge-jar не найден.${NC}"; return 1; }
  else
    rm -f server.jar
    curl -fsSL --retry 3 --max-time 600 -o server.jar "$url" || return 1
    [ ! -s server.jar ] && { echo -e "${RED}Файл пустой.${NC}"; return 1; }
    JAR_NAME="server.jar"
  fi

  echo "eula=true" > eula.txt
  write_start_script
  return 0
}

write_start_script() {
  cat > "${SERVER_DIR}/start.sh" <<EOF
#!/usr/bin/env bash
cd "\$(dirname "\$0")"
exec "$(java_bin)" -Xms${RAM_MIN:-512}M -Xmx${RAM_MAX:-1024}M -XX:+UseG1GC -jar "${JAR_NAME:-server.jar}" nogui
EOF
  chmod +x "${SERVER_DIR}/start.sh"
}

# =============================================================
#  Действия меню
# =============================================================
do_install() {
  if ! need curl || ! need jq; then
    echo -e "${RED}Не хватает curl или jq. Перезапустите install.sh.${NC}"
    pause; return
  fi
  if ! select_core; then pause; return; fi
  if ! select_version; then pause; return; fi
  echo
  if download_jar "$SEL_VERSION"; then
    CORE="$SEL_CORE"; VERSION="$SEL_VERSION"; save_cfg
    echo
    echo -e "${GREEN}Готово! Ядро ${CORE} ${VERSION} установлено.${NC}"
    echo -e "${DIM}ОЗУ по умолчанию: ${RAM_MIN}-${RAM_MAX} MB. Их можно поменять в меню.${NC}"
  else
    echo -e "${RED}Установка не удалась. Проверьте интернет и версию.${NC}"
  fi
  pause
}

do_start_console() {
  if [ ! -f "${SERVER_DIR}/${JAR_NAME:-server.jar}" ]; then
    echo -e "${RED}Сервер не установлен. Сначала пункт 1.${NC}"; pause; return
  fi
  echo -e "${DIM}Запуск... (Ctrl+C — остановить)${NC}"
  echo
  cd "$SERVER_DIR" || return
  "$(java_bin)" -Xms"${RAM_MIN}"M -Xmx"${RAM_MAX}"M -XX:+UseG1GC -jar "$JAR_NAME" nogui
  pause
}

do_start_bg() {
  if [ ! -f "${SERVER_DIR}/${JAR_NAME:-server.jar}" ]; then
    echo -e "${RED}Сервер не установлен. Сначала пункт 1.${NC}"; pause; return
  fi
  if [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE" 2>/dev/null)" 2>/dev/null; then
    echo -e "${YELLOW}Сервер уже запущен.${NC}"; pause; return
  fi
  cd "$SERVER_DIR" || return
  nohup "$(java_bin)" -Xms"${RAM_MIN}"M -Xmx"${RAM_MAX}"M -XX:+UseG1GC \
    -jar "$JAR_NAME" nogui > "$LOG_FILE" 2>&1 &
  echo $! > "$PID_FILE"
  echo -e "${GREEN}Запущено в фоне (PID $(cat "$PID_FILE")).${NC}"
  echo -e "${DIM}Лог: ${LOG_FILE}${NC}"
  pause
}

do_stop() {
  if [ ! -f "$PID_FILE" ]; then
    echo -e "${YELLOW}PID-файл не найден — сервер не запущен через меню.${NC}"
    pause; return
  fi
  local pid
  pid=$(cat "$PID_FILE")
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" && echo -e "${GREEN}Сигнал остановки отправлен (PID ${pid}).${NC}"
    sleep 1
    kill -0 "$pid" 2>/dev/null && echo -e "${YELLOW}Процесс ещё жив — подождите или наберите: kill -9 ${pid}${NC}"
  else
    echo -e "${YELLOW}Процесс уже не активен.${NC}"
  fi
  rm -f "$PID_FILE"
  pause
}

do_log() {
  if [ ! -f "$LOG_FILE" ]; then
    echo -e "${RED}Лог-файл не найден. Запустите сервер в фоне (пункт 3).${NC}"
    pause; return
  fi
  echo -e "${DIM}Лог сервера (Ctrl+C — выйти)...${NC}"
  tail -f "$LOG_FILE"
}

do_ram() {
  echo
  read -r -p "Минимум ОЗУ в MB [${RAM_MIN}]: " a
  read -r -p "Максимум ОЗУ в MB [${RAM_MAX}]: " b
  [[ "$a" =~ ^[0-9]+$ ]] && RAM_MIN="$a"
  [[ "$b" =~ ^[0-9]+$ ]] && RAM_MAX="$b"
  if [ "$RAM_MIN" -gt "$RAM_MAX" ]; then
    echo -e "${YELLOW}Минимум больше максимума — выравниваю.${NC}"
    RAM_MIN="$RAM_MAX"
  fi
  save_cfg; write_start_script
  echo -e "${GREEN}ОЗУ: ${RAM_MIN}-${RAM_MAX} MB.${NC}"
  pause
}

do_properties() {
  local f="${SERVER_DIR}/server.properties"
  if [ ! -f "$f" ]; then
    echo -e "${RED}server.properties не найден — запустите сервер один раз.${NC}"
    pause; return
  fi
  local key val
  echo
  echo -e "${BOLD}Настройка server.properties${NC}"
  echo " 1) port          2) motd          3) max-players"
  echo " 4) difficulty    5) online-mode   6) view-distance"
  echo
  read -r -p "Пункт: " p
  case "$p" in
    1) key="server-port" ;;
    2) key="motd" ;;
    3) key="max-players" ;;
    4) key="difficulty" ;;
    5) key="online-mode" ;;
    6) key="view-distance" ;;
    *) echo -e "${RED}Неверный пункт.${NC}"; pause; return ;;
  esac
  val=$(grep -m1 "^${key}=" "$f" | cut -d= -f2-)
  read -r -p "${key} [${val:-не задано}]: " nv
  [ -z "$nv" ] && nv="$val"
  [ -z "$nv" ] && { echo -e "${RED}Пустое значение.${NC}"; pause; return; }
  if grep -q "^${key}=" "$f"; then
    sed -i "s|^${key}=.*|${key}=${nv}|" "$f"
  else
    echo "${key}=${nv}" >> "$f"
  fi
  echo -e "${GREEN}Сохранено: ${key}=${nv}${NC}"
  echo -e "${DIM}Изменения применятся после перезапуска сервера.${NC}"
  pause
}

do_java() {
  echo
  echo -e "${DIM}Текущая Java: $(java_info)${NC}"
  read -r -p "Путь к java (Enter — оставить «java»): " p
  if [ -z "$p" ]; then
    JAVA_BIN=""
  elif [ -x "$p" ]; then
    JAVA_BIN="$p"
  else
    echo -e "${RED}Файл не найден или не исполняемый.${NC}"; pause; return
  fi
  save_cfg; write_start_script
  echo -e "${GREEN}Java: ${JAVA_BIN:-java}${NC}"
  pause
}

do_delete() {
  echo -e "${RED}ВНИМАНИЕ: это удалит все файлы сервера (мир, настройки).${NC}"
  read -r -p "Точно удалить? (y/N): " a
  if [[ "$a" =~ ^[Yy]$ ]]; then
    if [ -f "$PID_FILE" ]; then
      local pid
      pid=$(cat "$PID_FILE" 2>/dev/null || echo "")
      [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && kill "$pid" 2>/dev/null || true
    fi
    rm -rf "$SERVER_DIR" "$CFG_FILE" "$PID_FILE" "$LOG_FILE"
    CORE=""; VERSION=""; JAR_NAME=""
    echo -e "${GREEN}Удалено.${NC}"
  else
    echo -e "${DIM}Отменено.${NC}"
  fi
  pause
}

# =============================================================
#  Главное меню
# =============================================================
main_menu() {
  while true; do
    clear 2>/dev/null || true
    echo -e "${CYAN}==========================================${NC}"
    echo -e "${BOLD}   MINECRAFT SERVER  ·  TERMUX${NC}"
    echo -e "${CYAN}==========================================${NC}"
    echo -e " Ядро:   ${GREEN}${CORE:-не установлено}${NC}"
    echo -e " Версия: ${GREEN}${VERSION:-—}${NC}"
    echo -e " ОЗУ:    ${GREEN}${RAM_MIN}-${RAM_MAX} MB${NC}"
    echo -e " Java:   ${DIM}$(java_info)${NC}"
    echo -e " Статус: $(status_text)"
    echo -e " Туннель: ${GREEN}$(cat "${BASE_DIR}/tunnel/active.cfg" 2>/dev/null || echo "не настроен")${NC}"
    line
    echo "  1) Установить / сменить ядро"
    echo "  2) Запустить в консоли"
    echo "  3) Запустить в фоне"
    echo "  4) Остановить сервер"
    echo "  5) Лог сервера (tail -f)"
    echo "  6) Настроить ОЗУ"
    echo "  7) server.properties"
    echo "  8) Путь к Java"
    echo "  9) Удалить сервер"
    echo "  T) Туннель / доступ извне (игра с других сетей)"
    echo "  0) Выход"
    line
    echo -e "${DIM}Папка сервера: ${SERVER_DIR}${NC}"
    echo
    read -r -p "Выберите действие: " a
    case "$a" in
      1) do_install ;;
      2) do_start_console ;;
      3) do_start_bg ;;
      4) do_stop ;;
      5) do_log ;;
      6) do_ram ;;
      7) do_properties ;;
      8) do_java ;;
      9) do_delete ;;
      T|t)
        if [ -f "${BASE_DIR}/tunnel.sh" ]; then
          bash "${BASE_DIR}/tunnel.sh"
        else
          echo -e "${RED}tunnel.sh не найден. Перезапустите install.sh.${NC}"; pause
        fi ;;
      0) echo -e "${GREEN}До встречи!${NC}"; exit 0 ;;
      *) echo -e "${RED}Неверный пункт.${NC}"; pause ;;
    esac
  done
}

# ---------- Старт ----------
load_cfg
mkdir -p "$BASE_DIR" "$SERVER_DIR"
main_menu
