#!/bin/bash
set -euo pipefail

V2RAYA_INSTALLER_URL="https://github.com/v2rayA/v2rayA-installer/raw/main/installer.sh"
MY_REPO="https://raw.githubusercontent.com/pretty-fridge/vpn_installer/main"
V2RAYA_URL="http://127.0.0.1:2017"

declare -A SYSTEMD_SHA256=(
  ["sub-convert.service"]="7e6c5224c1e3fcb7535fe8266a5386ced4bb8d4ad5ca89aef5d2e5d116aff9fd"
  ["sub-convert.timer"]="d49ff5ad2574460768503b3b2db09d16164b9de7397bedf9dcd6d68b3d224836"
  ["sub-http.service"]="57394aeddca15f8969d1c699d27e944d39c742ced9ec4e9a4c8d315fc437ad93"
  ["vpntester.service"]="e3c6f2fbdf9c294130639c709af9523123e6b3bb766a04068bfbaec1c5c5b0a7"
  ["vpntester.timer"]="8e9dfc80710a76c23ce38be02bf85e2130617b52c48de393344dcbe495f0443b"
)

declare -A SCRIPTS_SHA256=(
  ["sub-convert"]="cbe9483eaad0a01b04a98b2ff016709ef1a2cf608491e3cafdcc55785eae9970"
  ["vpntester"]="ee6870278e1d9774d526bca0465a2058b92a05979e9f34952b9991f895ebe497"
  ["example.env"]="f88d1273cfbf4c022ff3a023881398430b0abbf1ddf1c41faf9210b6996f4ba0"
  ["RoutingA.txt"]="150259da9ec0875f2c61cf7ec7887e421fa36e1543d1f77efa4ad2a3be9278db"
  ["enable-sub-import"]="6ba0ef72d0700e2283fe98c6f156b81bc52c6a74271b2e2ce834e0dfbec22b77"
)

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

set_matrix_notify() {
  local env_file="$1"
  local reply=""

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
  sed -i "s|__MATRIX_USER_TOKEN__|$reply|g" "$env_file"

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
  local file_name="$1"
  local -n hash_name="$2"
  local expected="${hash_name[$file_name]:-}"
  local tmp_file="$TMP_DIR/$file_name"
  local actual

  if [ -z "$expected" ]; then
    echo "Error: expected SHA-256 not found for $file_name in $2" >&2
    return 1
  fi

  actual="$(sha256sum "$tmp_file" | awk '{print $1}')"

  if [ "$actual" != "$expected" ]; then
    echo "Error: SHA-256 checksum mismatch for $file_name" >&2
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

# Проверка прав root
if [ "$(id -u)" -ne 0 ]; then
  echo "Запустите скрипт с использованием прав sudo" >&2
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

systemctl enable --now v2raya
wait_for_v2raya
groupadd matrix-notify

# Загрузка и проверка хеша для systemd файлов
echo "Загружаю и проверяю systemd конфиги"
for file_name in "${!SYSTEMD_SHA256[@]}"; do
  tmp_file="$TMP_DIR/$file_name"
  dest_file="/etc/systemd/system/$file_name"

  wget -qO "$tmp_file" "$MY_REPO/systemd/$file_name"
  if ! check_hash "$file_name" SYSTEMD_SHA256; then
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
ADMIN_PASS="$(openssl rand -hex 10)"

echo "Загружаю и проверяю скрипты"
for file_name in "${!SCRIPTS_SHA256[@]}"; do
  tmp_file="$TMP_DIR/$file_name"
  dest_file="/usr/local/bin/$file_name"

  wget -qO "$tmp_file" "$MY_REPO/$file_name"
  if ! check_hash "$file_name" SCRIPTS_SHA256; then
    exit 1
  fi

  if [ "$file_name" = "example.env" ]; then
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
      exit 1
    fi

    sed -i "s|__V2RAYA_TOKEN__|$TOKEN|g" "$tmp_file"
    cp "$tmp_file" "/etc/home-vpn.env"
    chown "root:$target_user" "/etc/home-vpn.env"
    chmod 640 "/etc/home-vpn.env"
  elif [ "$file_name" = "RoutingA.txt" ]; then
    continue
  else
    cp "$tmp_file" "$dest_file"
    chmod 755 "$dest_file"
  fi
done

systemctl daemon-reload
systemctl enable --now vpntester.timer
echo "Скрипты успешно проверены и установлены"

echo "Настраиваю конфигурацию v2raya"
curl -sSf -X PUT "$V2RAYA_URL/api/setting" \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"transparent":"pac","transparentType":"tproxy","ipforward":true,"portSharing":false,"tproxyExcludedInterfaces":"docker*,veth*,wg*,ppp*,br-*","tunAutoRoute":true,"tunRouteShellType":"","tunRouteShellPath":"","tunSetupScript":"","tunTeardownScript":"","tunExcludeProcesses":"","pacMode":"routingA","pacAutoUpdateMode":"none","pacAutoUpdateIntervalHour":0,"subscriptionAutoUpdateMode":"auto_update_at_intervals","subscriptionAutoUpdateIntervalHour":1,"proxyModeWhenSubscribe":"proxy","tcpFastOpen":"default","logLevel":"info","inboundSniffing":"http,tls,quic","routeOnly":false,"muxOn":"no","mux":8}' > /dev/null

set_routinga
echo "Конфигурация v2raya успешно завершена"
panel_url=$(hostname -I | awk '{print $1}')
print_finish_summary "http://$panel_url:2017" "$ADMIN_USER" "$ADMIN_PASS"
