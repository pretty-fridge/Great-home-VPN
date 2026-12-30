#!/bin/bash
set -euo pipefail

V2RAYA_INSTALLER_URL="https://github.com/v2rayA/v2rayA-installer/raw/main/installer.sh"
MY_REPO="https://raw.githubusercontent.com/pretty-fridge/Great-home-VPN/stage"
V2RAYA_URL="http://127.0.0.1:2017"
CONFIG_DIR='/etc/great-home-vpn'

declare -A SYSTEMD_SHA256=(
  ["sub-convert.service"]="7e6c5224c1e3fcb7535fe8266a5386ced4bb8d4ad5ca89aef5d2e5d116aff9fd"
  ["sub-convert.timer"]="d49ff5ad2574460768503b3b2db09d16164b9de7397bedf9dcd6d68b3d224836"
  ["sub-http.service"]="57394aeddca15f8969d1c699d27e944d39c742ced9ec4e9a4c8d315fc437ad93"
  ["vpntester.service"]="e3c6f2fbdf9c294130639c709af9523123e6b3bb766a04068bfbaec1c5c5b0a7"
  ["vpntester.timer"]="5494d4a552c1e5ee3f66ad765b6be70cc8f2abc72674985b265233772fb4a60c"
)

declare -A SCRIPTS_SHA256=(
  ["sub-convert"]="ee82a6a61799b2a1a12fccd82c5523c287c338a61658fb2835ec01fcf71a88f6"
  ["vpntester"]="87fe7b10d3dd686683448d1819306ad3c4e6a7402adbadb623e33b4c47d87ec5"
  ["enable-sub-import"]="254f66d38d40887694cf59617ec367b85e20899cd3a82679c4a061a28ac7560b"
)

declare -A CONFIG_SHA256=(
  ["secure-dns.conf"]="23861c7ab97acdc2915c886aa12b715775949aa939bb6fa473dd04c0d2f3b398"
  ["example.env"]="f88d1273cfbf4c022ff3a023881398430b0abbf1ddf1c41faf9210b6996f4ba0"
  ["RoutingA.txt"]="150259da9ec0875f2c61cf7ec7887e421fa36e1543d1f77efa4ad2a3be9278db"
)

TMP_DIR="$(mktemp -d)" || exit 1
trap 'rm -rf -- "${TMP_DIR:?}"' EXIT

escape_sed_repl() {
  printf '%s\n' "$1" | sed 's/[&|\]/\\&/g'
}

set_matrix_notify() {
  local env_file="$1"
  local reply=""
  local reply_esc

  printf "Введите домен Matrix-сервера:\n" > /dev/tty
  read -r reply < /dev/tty || reply=""
  reply="${reply:-matrix.org}"
  reply="${reply#https://}"
  reply="${reply#http://}"
  sed -i "s|__MATRIX_SERVER__|https://$reply|g" "$env_file"

  reply=""
  while [ -z "$reply" ]; do
    printf "Введите токен пользователя, от имени которого будут приходить уведомления:\n" > /dev/tty
    read -r reply < /dev/tty || reply=""
    if [ -z "$reply" ]; then
      echo "Введите корректное значение" > /dev/tty
    fi
  done
  reply_esc="$(escape_sed_repl "$reply")"
  sed -i "s|__MATRIX_USER_TOKEN__|$reply_esc|g" "$env_file"

  reply=""
  while [ -z "$reply" ]; do
    printf "Введите ID комнаты, в которую будут приходить уведомления:\n" > /dev/tty
    read -r reply < /dev/tty || reply=""
    if [ -z "$reply" ]; then
      echo "Введите корректное значение" > /dev/tty
    fi
  done
  sed -i "s|__ROOM_ID__|$reply|g" "$env_file"
}

wait_for_v2raya() {
  local i
  for i in $(seq 1 20); do
    if curl -sS -m 2 "$V2RAYA_URL/api/touch" > /dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "Ошибка: v2rayA не отвечает на $V2RAYA_URL спустя 20 секунд." >&2
  return 1
}

take_v2raya_token() {
  local payload response
  payload="$(jq -nc --arg u "$ADMIN_USER" --arg p "$ADMIN_PASS" '{username: $u, password: $p}')"
  response="$(curl -sS -X POST "$V2RAYA_URL/api/account" \
    -H "Content-Type: application/json" \
    -d "$payload")"

  jq -r '.data.token // empty' <<<"$response"
}

print_finish_summary() {
  local panel_url="$1"
  local panel_user="$2"
  local panel_pass="$3"

  local bold="" green="" cyan="" reset=""
  if [ -t 1 ]; then
    bold=$'\033[1m'
    green=$'\033[32m'
    cyan=$'\033[36m'
    reset=$'\033[0m'
  fi

  printf '\n'
  printf '%s┌──────────────────────────────────────────────────┐%s\n' "$green" "$reset"
  printf '%s│%s %sУстановка завершена%s                              %s│%s\n' "$green" "$reset" "$bold" "$reset" "$green" "$reset"
  printf '%s├──────────────────────────────────────────────────┤%s\n' "$green" "$reset"
  printf '%s│%s Панель : %s%-39s%s %s│%s\n' "$green" "$reset" "$cyan" "$panel_url" "$reset" "$green" "$reset"
  printf '%s│%s Логин  : %-39s %s│%s\n' "$green" "$reset" "$panel_user" "$green" "$reset"
  printf '%s│%s Пароль : %s%-39s%s %s│%s\n' "$green" "$reset" "$bold" "$panel_pass" "$reset" "$green" "$reset"
  printf '%s└──────────────────────────────────────────────────┘%s\n' "$green" "$reset"
  printf '\n%sПодсказка:%s если подписка не импортируется в веб-панели или появляется ошибка о недоступности VPN-клиента,\n' "$bold" "$reset"
  printf 'выполните: %ssudo enable-sub-import%s\n\n' "$cyan" "$reset"
}

check_hash() {
  local file_path="$1"
  local -n hash_name="$2"
  local file_key="${file_path##*/}"
  local expected="${hash_name[$file_key]:-}"
  local actual

  if [ -z "$expected" ]; then
    echo "Error: expected SHA-256 not found for $file_path in $2" >&2
    return 1
  fi

  actual="$(sha256sum "$file_path" | awk '{print $1}')"

  if [ "$actual" != "$expected" ]; then
    echo "Error: SHA-256 checksum mismatch for $file_path" >&2
    return 1
  fi
}

set_routinga() {
  local routinga_file="$TMP_DIR/RoutingA.txt"
  local payload
  payload="$(jq -nc --rawfile rules "$routinga_file" '{routingA: $rules}')"
  curl -sSf -X PUT "$V2RAYA_URL/api/routingA" \
    -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d "$payload" > /dev/null || echo "Не удалось экспортировать RoutingA файл" >&2
}

set_tproxy_white_ip() {
  curl -sSf -X PUT "$V2RAYA_URL/api/tproxyWhiteIpGroups" \
    -H "Authorization: Bearer $TOKEN" \
    -H "Content-Type: application/json" \
    -d '{"countryCodes":["PRIVATE"],"customIps":["9.9.9.9/32","149.112.112.112/32","1.1.1.1/32","1.0.0.1/32"]}' > /dev/null || echo "Не удалось настроить tproxy white ip" >&2
}

set_base_settings() {
  curl -sSf -X PUT "$V2RAYA_URL/api/setting" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"transparent":"pac","transparentType":"tproxy","ipforward":true,"portSharing":false,"tproxyExcludedInterfaces":"docker*,veth*,wg*,ppp*,br-*","tunAutoRoute":true,"tunRouteShellType":"","tunRouteShellPath":"","tunSetupScript":"","tunTeardownScript":"","tunExcludeProcesses":"","pacMode":"routingA","pacAutoUpdateMode":"none","pacAutoUpdateIntervalHour":0,"subscriptionAutoUpdateMode":"auto_update_at_intervals","subscriptionAutoUpdateIntervalHour":1,"proxyModeWhenSubscribe":"direct","tcpFastOpen":"default","logLevel":"info","nodeProbeMode":"proxy","nodeProbeUrl":"http://www.youtube.com/generate_204","inboundSniffing":"http,tls,quic","routeOnly":false,"muxOn":"no","mux":8,"dnsMode":"off"}' > /dev/null || return 1
}

configure_env() {
  local tmp_file="$1"
  ADMIN_PASS="$(openssl rand -hex 10)"
  printf "Настроить уведомления в Matrix? [y/N]: " > /dev/tty
  read -r REPLY < /dev/tty || REPLY=""

  case "${REPLY,,}" in
    y|yes|д|да)
      set_matrix_notify "$tmp_file"
      ;;
    *)
      ;;
  esac

  TOKEN="$(take_v2raya_token)"
  if [ -z "$TOKEN" ]; then
    echo "Error: couldn't get v2raya token" >&2
    return 1
  fi

  sed -i "s|__V2RAYA_TOKEN__|$TOKEN|g" "$tmp_file"
}



# Проверка прав root
if [ "$(id -u)" -ne 0 ]; then
  echo "Запустите скрипт с использованием прав sudo" >&2
  exit 1
fi

IS_UPDATE=false
if [ -f "$CONFIG_DIR/.env" ]; then
  IS_UPDATE=true
  echo "Запуск в режиме обновления..."
fi

IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}')"
if [ -z "$IP" ]; then
  echo "Ошибка: не удалось определить локальный IP-адрес сервера." >&2
  exit 1
fi

target_user="${SUDO_USER:-}"
if [ -z "$target_user" ] || [ "$target_user" = "root" ]; then
  target_user="$(awk -F: '$3 >= 1000 && $3 < 65534 {print $1; exit}' /etc/passwd || true)"
fi
target_user="${target_user:-root}"

apt update -y
apt install -y wget curl jq openssl iptables
install -d -m 755 -o "$target_user" -g "$target_user" /var/www/sub

echo "Запуск установки v2rayA с Xray..."
if ! sh -c "$(wget -qO- "$V2RAYA_INSTALLER_URL")" @ --with-xray; then
  echo "Ошибка при выполнении установщика v2rayA." >&2
  exit 1
fi
echo "Все инструкции выше вам выполнять не нужно. Скрипт выполняет их автоматически"
sleep 2
systemctl enable --now v2raya
wait_for_v2raya
groupadd -f matrix-notify
mkdir -p /etc/great-home-vpn

# Загрузка и проверка хеша для systemd файлов
echo "Загружаю и проверяю systemd конфиги"
for file_name in "${!SYSTEMD_SHA256[@]}"; do
  tmp_file="$TMP_DIR/$file_name"
  dest_file="/etc/systemd/system/$file_name"

  wget -qO "$tmp_file" "$MY_REPO/systemd/$file_name"
  if ! check_hash "$tmp_file" SYSTEMD_SHA256; then
    exit 1
  fi

  if [[ "$file_name" == *.service ]]; then
    sed -i "s|__USER__|$target_user|g" "$tmp_file"
  fi

  cp "$tmp_file" "$dest_file"
  chmod 644 "$dest_file"
done

cat <<'EOF' > /etc/sysctl.d/99-v2raya-gateway.conf
net.ipv4.ip_forward = 1
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.default.rp_filter = 0
EOF

sysctl --system

echo "Файлы systemd успешно проверены и установлены"
ADMIN_USER="admin"
ADMIN_PASS=""
TOKEN=""

echo "Загружаю и проверяю скрипты"
for file_name in "${!SCRIPTS_SHA256[@]}"; do
  tmp_file="$TMP_DIR/$file_name"
  dest_file="/usr/local/bin/$file_name"

  wget -qO "$tmp_file" "$MY_REPO/$file_name"
  if ! check_hash "$tmp_file" SCRIPTS_SHA256; then
    exit 1
  fi
  cp "$tmp_file" "$dest_file"
  chmod 755 "$dest_file"
done


echo "Настраиваю безопасный DNS"

for file_name in "${!CONFIG_SHA256[@]}"; do
  tmp_file="$TMP_DIR/$file_name"
  dns_conf="/etc/systemd/resolved.conf.d/secure-dns.conf"
  #dest_file="/usr/local/bin/$file_name"

  if [ "$file_name" = "secure-dns.conf" ]; then
    wget -qO "$tmp_file" "$MY_REPO/config/dns/secure-dns.conf"
    if ! check_hash "$tmp_file" CONFIG_SHA256; then
      exit 1
    fi
    sed -i "s|__IP__|$IP|g" "$tmp_file"
    mkdir -p /etc/systemd/resolved.conf.d
    cp "$tmp_file" "$dns_conf"
    chmod 644 "$dns_conf"

  elif [ "$file_name" = "example.env" ]; then
    wget -qO "$tmp_file" "$MY_REPO/$file_name"
    if ! check_hash "$tmp_file" CONFIG_SHA256; then
      exit 1
    fi
    if [ "$IS_UPDATE" = true ]; then
      echo "Конфиг файл уже существует — сохраняю текущие настройки."
      continue
    fi
    configure_env "$tmp_file" || exit 1
    cp "$tmp_file" "$CONFIG_DIR/.env"
    chown "root:matrix-notify" "$CONFIG_DIR/.env"
    chmod 640 "$CONFIG_DIR/.env"

  elif [ "$file_name" = "RoutingA.txt" ]; then
    wget -qO "$tmp_file" "$MY_REPO/config/RoutingA.txt"
    if ! check_hash "$tmp_file" CONFIG_SHA256; then
      exit 1
    fi
    continue
  fi
done


if ! dpkg -s systemd-resolved >/dev/null 2>&1; then
  apt install -y systemd-resolved
fi


systemctl enable --now systemd-resolved
if [ ! -L /etc/resolv.conf ] || [ "$(readlink -f /etc/resolv.conf)" != "/run/systemd/resolve/stub-resolv.conf" ]; then
  [ -f /etc/resolv.conf ] && cp -a /etc/resolv.conf /etc/resolv.conf.bak
  ln -sf /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
fi


if [ "$IS_UPDATE" = false ]; then
  echo "Настраиваю конфигурацию v2raya"
  set_base_settings || echo "Не удалось установить базовые настройки v2raya"
  set_tproxy_white_ip
  set_routinga
  echo "Конфигурация v2raya успешно завершена"
else
  echo "Настройки v2rayA сохранены без изменений."
fi

systemctl restart systemd-resolved
systemctl enable --now vpntester.timer
systemctl try-restart sub-http.service sub-convert.timer vpntester.timer
systemctl daemon-reload

if [ "$IS_UPDATE" = false ]; then
  print_finish_summary "http://$IP:2017" "$ADMIN_USER" "$ADMIN_PASS"
else
  printf '\nОбновление завершено. Веб-панель: http://%s:2017\n\n' "$IP"
fi
