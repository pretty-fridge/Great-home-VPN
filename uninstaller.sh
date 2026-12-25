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
systemctl daemon-reload

echo "Всё успешно удалено"
