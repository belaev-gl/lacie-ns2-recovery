#!/bin/bash
# Деплой демона кнопки питания на LaCie NS2 (Debian, sysvinit).
# Использование: bash deploy_power_button.sh [user@nas]
# По умолчанию: root@<nas-ip> (пароль спросит ssh, либо sshpass -p root bash ...)
set -e
NAS="${1:-root@<nas-ip>}"
HOST="${NAS#*@}"
DIR="$(cd "$(dirname "$0")" && pwd)"

echo "=== 1. Доступность NAS"
ping -c1 -W2 "$HOST" >/dev/null || { echo "NAS не пингуется ($HOST)"; exit 1; }

echo "=== 2. Ядро и модуль gpio-keys на NAS"
ssh "$NAS" 'uname -r
  find /lib/modules/$(uname -r) -name "gpio-keys.ko*" | head -1 \
    || { echo "!! gpio-keys.ko не найден в /lib/modules (может быть встроен — проверим по /proc/modules)"; }
  grep -i gpio_keys /proc/modules || true' || exit 1

echo "=== 3. Копирование демона"
scp "$DIR/power_button_daemon.py" "$NAS:/usr/local/sbin/"
ssh "$NAS" 'chmod 755 /usr/local/sbin/power_button_daemon.py'

echo "=== 4. Автозагрузка модуля + строка в rc.local"
ssh "$NAS" 'bash -s' <<'REMOTE'
grep -q "^gpio-keys" /etc/modules 2>/dev/null || echo gpio-keys >> /etc/modules
if ! grep -q power_button_daemon /etc/rc.local 2>/dev/null; then
cat >> /etc/rc.local <<'RC'
# power button: short press = reboot, long hold = poweroff
(sleep 5; /usr/bin/python3 /usr/local/sbin/power_button_daemon.py >> /var/log/power-btn.log 2>&1 &)
RC
fi
echo "--- хвост /etc/rc.local:"
tail -6 /etc/rc.local
REMOTE

echo "=== 5. Живая проверка кнопки"
ssh "$NAS" 'modprobe gpio-keys 2>/dev/null || true
  found=0
  for d in /sys/class/input/event*; do
    n=$(cat "$d/device/name" 2>/dev/null) || continue
    echo "$d: $n"
    case "$n" in *[Pp]ower*|*gpio_keys*) found=1;; esac
  done
  [ "$found" = 1 ] && echo "OK: кнопка видна" || echo "!! кнопка НЕ видна"'

echo
echo "Демон стартует при следующей загрузке. Проверка вручную (на NAS):"
echo "  python3 /usr/local/sbin/power_button_daemon.py"
echo "  tail -f /var/log/power-btn.log"
