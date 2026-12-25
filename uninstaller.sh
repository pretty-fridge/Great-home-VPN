#!/bin/bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Запустите скрипт с использованием прав sudo" >&2
  exit 1
fi

sh -c "$(wget -qO- https://github.com/v2rayA/v2rayA-installer/raw/main/uninstaller.sh)"
sleep 3
systemctl disable --now sub-convert.timer sub-http.service vpntester.timer 2>/dev/null || true
rm -f /etc/systemd/system/{sub-convert.service,sub-convert.timer,sub-http.service,vpntester.service,vpntester.timer}
rm -f /usr/local/bin/{vpntester,sub-convert,enable-sub-import}
rm -f /etc/home-vpn.env
rm -rf /usr/local/etc/v2raya
rm -f /etc/sysctl.d/99-v2raya-gateway.conf
rm -f /etc/systemd/resolved.conf.d/secure-dns.conf

if [ -f /etc/resolv.conf.bak ]; then
  # До установки /etc/resolv.conf не вёл на systemd-resolved — возвращаем бэкап
  rm -f /etc/resolv.conf
  mv /etc/resolv.conf.bak /etc/resolv.conf
  systemctl disable --now systemd-resolved 2>/dev/null || true
else
  # До установки уже работал systemd-resolved — просто перезапускаем его
  systemctl restart systemd-resolved 2>/dev/null || true
fi
systemctl daemon-reload

echo "Всё успешно удалено"
