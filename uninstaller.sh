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
rm -f /etc/great-home-vpn/.env
echo "Файл с вашими подписками намерено не удалён, можете сделать это сами командой sudo rm -f /etc/great-home-vpn/urls.list"
echo "Или можете посмотреть его командой cat /etc/great-home-vpn/urls.list"
rm -rf /usr/local/etc/v2raya
rm -f /etc/sysctl.d/99-v2raya-gateway.conf
rm -f /etc/systemd/resolved.conf.d/secure-dns.conf

if [ -f /etc/resolv.conf.bak ]; then
  # До установки /etc/resolv.conf не вёл на systemd-resolved — возвращаем бэкап
  rm -f /etc/resolv.conf
  mv /etc/resolv.conf.bak /etc/resolv.conf
  systemctl disable --now systemd-resolved 2>/dev/null || true
else
  # Перезапускаем systemd-resolved и проверяем, остался ли рабочий DNS
  systemctl restart systemd-resolved 2>/dev/null || true
  if ! timeout 3 getent ahosts deb.debian.org >/dev/null 2>&1; then
    echo "Внимание: после удаления secure-dns.conf DNS не отвечает — прописываю резервный /etc/resolv.conf" >&2
    systemctl disable --now systemd-resolved 2>/dev/null || true
    rm -f /etc/resolv.conf
    printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' > /etc/resolv.conf
  fi
fi
systemctl daemon-reload

echo "Всё успешно удалено"
