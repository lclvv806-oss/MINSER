#!/usr/bin/env bash
# =============================================================
#  Туннели для Minecraft-сервера в Termux
#  Чтобы друзья из других сетей могли подключиться к серверу.
# =============================================================
set -u

BASE_DIR="${HOME}/mcserver"
TUNNEL_DIR="${BASE_DIR}/tunnel"
SERVER_PROPS="${BASE_DIR}/server/server.properties"
CFG_FILE="${TUNNEL_DIR}/active.cfg"
ADDR_FILE="${TUNNEL_DIR}/address.txt"

if [ -t 1 ]; then
  RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
  CYAN='\033[0;36m'; BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'
else
  RED=''; GREEN=''; YELLOW=''; CYAN=''; BOLD=''; DIM=''; NC=''
fi

pause() { echo; read -r -p "${DIM}Нажмите Enter для продолжения...${NC}" _ || true; }
line()  { echo -e "${CYAN}------------------------------------------${NC}"; }
need()  { command -v "$1" >/dev/null 2>&1; }

mkdir -p "$TUNNEL_DIR"

server_port() {
  local p=""
  if [ -f "$SERVER_PROPS" ]; then
    p=$(grep -m1 '^server-port=' "$SERVER_PROPS" | cut -d= -f2 | tr -d '\r')
  fi
  [[ "$p" =~ ^[0-9]+$ ]] || p="25565"
  echo "$p"
}

arch() {
  case "$(uname -m)" in
    aarch64|arm64) echo "aarch64" ;;
    x86_64|amd64)  echo "amd64" ;;
    armv7*|armv6*) echo "armv7" ;;
    *) echo "unknown" ;;
  esac
}

PLAYIT_BIN="${TUNNEL_DIR}/playit"
CF_BIN="${TUNNEL_DIR}/cloudflared"

PLAYIT_URL="https://github.com/playit-cloud/playit-agent/releases/latest/download/playit-linux-$(arch)"
case "$(arch)" in
  aarch64) CF_URL="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-arm64" ;;
  amd64)   CF_URL="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64" ;;
  armv7)   CF_URL="https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-arm" ;;
  *)       CF_URL="" ;;
esac

save_active() { echo "$1" > "$CFG_FILE"; }
active_kind() { [ -f "$CFG_FILE" ] && cat "$CFG_FILE" || echo ""; }

pid_for() {
  local f="${TUNNEL_DIR}/$1.pid"
  [ -f "$f" ] && cat "$f" || echo ""
}

is_running() {
  local p
  p=$(pid_for "$1")
  [ -n "$p" ] && kill -0 "$p" 2>/dev/null
}

extract_addr() {
  local kind="$1" log="$2"
  [ -f "$log" ] || return 0
  case "$kind" in
    playit)
      grep -oE '[A-Za-z0-9-]+\.playit\.gg:[0-9]+' "$log" | head -n1 ;;
    cloudflare)
      grep -oE 'tcp://[^[:space:]]+\.trycloudflare\.com:[0-9]+' "$log" | head -n1
      ;;
    pinggy)
      grep -oE 'tcp://[^[:space:]]*pinggy[^[:space:]]*' "$log" | head -n1 ;;
  esac
}

download_bin() {
  local url="$1" out="$2" name="$3"
  if [ -z "$url" ]; then
    echo -e "${RED}Нет сборки под вашу архитектуру ($(uname -m)).${NC}"
    return 1
  fi
  echo -e "${DIM}Скачиваю ${name} ...${NC}"
  if curl -fsSL --retry 3 --max-time 600 -o "$out" "$url"; then
    chmod +x "$out"
    echo -e "${GREEN}${name} готов.${NC}"
    return 0
  fi
  echo -e "${RED}Не удалось скачать ${name}.${NC}"
  return 1
}

start_bg() {
  local kind="$1" cmd="$2" log="${TUNNEL_DIR}/$1.log" pidfile="${TUNNEL_DIR}/$1.pid"
  if is_running "$kind"; then
    echo -e "${YELLOW}Туннель уже запущен (PID $(pid_for "$kind")).${NC}"
    return 0
  fi
  : > "$log"
  nohup bash -c "$cmd" >> "$log" 2>&1 &
  echo $! > "$pidfile"
  save_active "$kind"
  echo -e "${GREEN}Туннель запущен (PID $(cat "$pidfile")).${NC}"
  echo -e "${DIM}Лог: ${log}${NC}"
  echo -e "${DIM}Ждите 5–15 секунд, затем пункт 5 покажет адрес.${NC}"
}

stop_tunnel() {
  local kind="$1" pid
  pid=$(pid_for "$kind")
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    pkill -P "$pid" 2>/dev/null || true
    kill "$pid" 2>/dev/null || true
    sleep 1
    kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null || true
    echo -e "${GREEN}Туннель остановлен.${NC}"
  else
    echo -e "${YELLOW}Туннель не запущен.${NC}"
  fi
  rm -f "${TUNNEL_DIR}/${kind}.pid"
}

# ---------- playit.gg ----------
menu_playit() {
  local port
  port=$(server_port)
  while true; do
    clear 2>/dev/null || true
    echo -e "${CYAN}==== playit.gg (лучший вариант для игр) ====${NC}"
    echo -e " Порт сервера: ${GREEN}${port}${NC}"
    echo -e " Статус: $(is_running playit && echo -e "${GREEN}запущен${NC}" || echo -e "${DIM}не запущен${NC}")"
    line
    echo "  1) Установить агент"
    echo "  2) Запустить (первый раз — настройка)"
    echo "  3) Запустить в фоне"
    echo "  4) Остановить"
    echo "  5) Лог (настройка / адрес)"
    echo "  0) Назад"
    line
    read -r -p "Выбор: " a
    case "$a" in
      1) download_bin "$PLAYIT_URL" "$PLAYIT_BIN" "playit agent" ;;
      2)
        if [ ! -x "$PLAYIT_BIN" ]; then echo -e "${RED}Сначала пункт 1.${NC}"; else
          echo -e "${YELLOW}Первый запуск:${NC}"
          echo " 1. Откройте ссылку, которую покажет агент (playit.gg/claim/...)"
          echo " 2. Войдите через Google/Discord"
          echo " 3. Add a tunnel → Minecraft Java → localhost:${port}"
          echo " 4. Скопируйте выданный адрес и дайте его друзьям"
          echo
          echo -e "${DIM}Запуск агента (Ctrl+C — выход)...${NC}"
          "$PLAYIT_BIN" 2>&1 | tee "${TUNNEL_DIR}/playit.log"
          save_active "playit"
        fi ;;
      3) [ -x "$PLAYIT_BIN" ] && start_bg playit "exec '$PLAYIT_BIN' 2>&1" || echo -e "${RED}Сначала пункт 1.${NC}" ;;
      4) stop_tunnel playit ;;
      5)
        [ -f "${TUNNEL_DIR}/playit.log" ] && tail -f "${TUNNEL_DIR}/playit.log" \
          || echo -e "${RED}Лога пока нет.${NC}" ;;
      0) return ;;
      *) echo -e "${RED}Неверный пункт.${NC}" ;;
    esac
    pause
  done
}

# ---------- Cloudflare Quick Tunnel ----------
menu_cloudflare() {
  local port
  port=$(server_port)
  while true; do
    clear 2>/dev/null || true
    echo -e "${CYAN}==== Cloudflare Quick Tunnel (без регистрации) ====${NC}"
    echo -e " Порт сервера: ${GREEN}${port}${NC}"
    echo -e " Статус: $(is_running cloudflare && echo -e "${GREEN}запущен${NC}" || echo -e "${DIM}не запущен${NC}")"
    line
    echo "  1) Установить cloudflared"
    echo "  2) Запустить туннель"
    echo "  3) Показать адрес"
    echo "  4) Остановить"
    echo "  5) Лог"
    echo "  0) Назад"
    line
    read -r -p "Выбор: " a
    case "$a" in
      1) download_bin "$CF_URL" "$CF_BIN" "cloudflared" ;;
      2)
        if [ ! -x "$CF_BIN" ]; then echo -e "${RED}Сначала пункт 1.${NC}"; else
          start_bg cloudflare "exec '$CF_BIN' tunnel --url tcp://127.0.0.1:${port} 2>&1"
        fi ;;
      3)
        local addr
        addr=$(extract_addr cloudflare "${TUNNEL_DIR}/cloudflare.log")
        if [ -n "$addr" ]; then
          echo "$addr" > "$ADDR_FILE"
          echo -e "${GREEN}Адрес для друзей: ${BOLD}${addr}${NC}"
        else
          echo -e "${YELLOW}Адрес ещё не появился. Подождите и повторите.${NC}"
        fi ;;
      4) stop_tunnel cloudflare ;;
      5)
        [ -f "${TUNNEL_DIR}/cloudflare.log" ] && tail -f "${TUNNEL_DIR}/cloudflare.log" \
          || echo -e "${RED}Лога пока нет.${NC}" ;;
      0) return ;;
      *) echo -e "${RED}Неверный пункт.${NC}" ;;
    esac
    pause
  done
}

# ---------- Pinggy через SSH ----------
menu_pinggy() {
  local port
  port=$(server_port)
  while true; do
    clear 2>/dev/null || true
    echo -e "${CYAN}==== Pinggy (SSH, без установки бинарей) ====${NC}"
    echo -e " Порт сервера: ${GREEN}${port}${NC}"
    line
    echo "  1) Установить openssh (pkg install openssh)"
    echo "  2) Запустить туннель (в консоли)"
    echo "  3) Запустить в фоне"
    echo "  4) Остановить"
    echo "  5) Показать адрес / лог"
    echo "  0) Назад"
    line
    read -r -p "Выбор: " a
    case "$a" in
      1)
        if command -v pkg >/dev/null 2>&1; then
          pkg install -y openssh >/dev/null 2>&1 && echo -e "${GREEN}openssh готов.${NC}" \
            || echo -e "${RED}Не удалось установить openssh.${NC}"
        else
          echo -e "${RED}pkg не найден — установите openssh вручную.${NC}"
        fi ;;
      2)
        if ! need ssh; then echo -e "${RED}Нет ssh. Сначала пункт 1.${NC}"; else
          echo -e "${DIM}После подключения скопируйте строку tcp://...pinggy.io:порт${NC}"
          ssh -p 443 -R0:"localhost:${port}" -o StrictHostKeyChecking=no -o ServerAliveInterval=30 a.pinggy.io 2>&1 \
            | tee "${TUNNEL_DIR}/pinggy.log"
          save_active "pinggy"
        fi ;;
      3)
        if ! need ssh; then echo -e "${RED}Нет ssh. Сначала пункт 1.${NC}"; else
          start_bg pinggy "exec ssh -p 443 -R0:localhost:${port} -o StrictHostKeyChecking=no -o ServerAliveInterval=30 a.pinggy.io 2>&1"
        fi ;;
      4) stop_tunnel pinggy ;;
      5)
        local addr
        addr=$(extract_addr pinggy "${TUNNEL_DIR}/pinggy.log")
        [ -n "$addr" ] && echo -e "${GREEN}Адрес: ${BOLD}${addr}${NC}" || echo -e "${YELLOW}Адрес пока не найден.${NC}"
        [ -f "${TUNNEL_DIR}/pinggy.log" ] && tail -n 20 "${TUNNEL_DIR}/pinggy.log" ;;
      0) return ;;
      *) echo -e "${RED}Неверный пункт.${NC}" ;;
    esac
    pause
  done
}

show_info() {
  clear 2>/dev/null || true
  echo -e "${CYAN}==========================================${NC}"
  echo -e "${BOLD}  Доступ к серверу из любого места${NC}"
  echo -e "${CYAN}==========================================${NC}"
  echo
  echo -e " ${BOLD}Варианты:${NC}"
  echo -e "  ${GREEN}playit.gg${NC}      — бесплатно, заточено под игры, UDP+TCP. Рекомендую."
  echo -e "  ${GREEN}Cloudflare${NC}      — без регистрации, только TCP, адрес меняется при перезапуске."
  echo -e "  ${GREEN}Pinggy (SSH)${NC}    — вообще без бинарей, нужен только openssh."
  echo
  echo -e " ${BOLD}Как играть друзьям:${NC}"
  echo "  1. У вас должен быть запущен сервер (пункт 2 или 3 в mcserver)"
  echo "  2. Запустите один из туннелей и скопируйте адрес вида host:port"
  echo "  3. В Minecraft: Многопользовательская игра → Добавить сервер → вставьте адрес"
  echo "  4. Если стоит онлайн-режим, друзья должны быть в Premium-аккаунте"
  echo
  echo -e " ${BOLD}Важно:${NC}"
  echo "  · Бесплатные туннели дают новый адрес при каждом перезапуске"
  echo "  · Телефон должен держать экран/процесс Termux активным (отключите батарею-оптимизацию)"
  echo "  · Для LAN без туннеля: адрес Wi‑Fi телефона + порт из server.properties"
  echo
  line
  local addr=""
  [ -f "$ADDR_FILE" ] && addr=$(cat "$ADDR_FILE")
  local k
  k=$(active_kind)
  echo -e " Активный туннель: ${GREEN}${k:-нет}${NC}"
  echo -e " Сохранённый адрес: ${GREEN}${addr:-—}${NC}"
  if [ -n "$k" ] && is_running "$k"; then
    local fromlog
    fromlog=$(extract_addr "$k" "${TUNNEL_DIR}/${k}.log")
    [ -n "$fromlog" ] && echo -e " Адрес из лога: ${BOLD}${fromlog}${NC}"
  fi
  echo
  pause
}

stop_all() {
  local k
  for k in playit cloudflare pinggy; do
    [ -f "${TUNNEL_DIR}/${k}.pid" ] && stop_tunnel "$k"
  done
  pause
}

# ---------- Главное меню туннелей ----------
menu() {
  while true; do
    clear 2>/dev/null || true
    echo -e "${CYAN}==========================================${NC}"
    echo -e "${BOLD}   ТУННЕЛЬ / ДОСТУП ИЗВНЕ${NC}"
    echo -e "${CYAN}==========================================${NC}"
    echo -e " Порт: ${GREEN}$(server_port)${NC}"
    echo -e " Активный: ${GREEN}$(active_kind)${NC} $(is_running "$(active_kind)" && echo -e "${GREEN}● работает${NC}" || echo -e "${DIM}○ не работает${NC}")"
    line
    echo "  1) playit.gg  — рекомендуется для игр"
    echo "  2) Cloudflare Quick Tunnel — без регистрации"
    echo "  3) Pinggy через SSH — без установки"
    echo "  4) Как дать адрес друзьям / справка"
    echo "  5) Остановить все туннели"
    echo "  0) Назад"
    line
    read -r -p "Выбор: " a
    case "$a" in
      1) menu_playit ;;
      2) menu_cloudflare ;;
      3) menu_pinggy ;;
      4) show_info ;;
      5) stop_all ;;
      0) exit 0 ;;
      *) echo -e "${RED}Неверный пункт.${NC}"; pause ;;
    esac
  done
}

menu
