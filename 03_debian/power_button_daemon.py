#!/usr/bin/env python3
# LaCie Network Space 2 (Kirkwood) — демон кнопки питания для Debian (sysvinit).
# Короткое нажатие (< SHORT_SEC)  -> reboot
# Долгое удержание (>= LONG_SEC)  -> poweroff (gpio-poweroff отрежет питание через GPIO 31)
# Отпускание в диапазоне SHORT..LONG -> ничего (защита от случайного ребута)
# Кнопка: gpio-keys "Power push button", GPIO 32 active-high, KEY_POWER.
# Запуск: /usr/local/sbin/power_button_daemon.py >> /var/log/power-btn.log 2>&1 &

import glob
import os
import select
import struct
import subprocess
import sys
import time

SHORT_SEC = 2.0   # отпускание раньше — перезагрузка
LONG_SEC = 4.0    # удержание дольше — выключение (срабатывает не дожидаясь отпускания)
LOG = "/var/log/power-btn.log"

EV_KEY = 0x01
KEY_POWER = 116
# armhf (32-bit): struct input_event = timeval(2x32) + type(u16) + code(u16) + value(s32) = 16 байт
EVENT_FMT = "=LLHHi"
EVENT_SIZE = struct.calcsize(EVENT_FMT)

REBOOT = ["/sbin/reboot", "/usr/sbin/reboot"]
POWEROFF = ["/sbin/poweroff", "/usr/sbin/poweroff"]


def log(msg):
    # stdout уходит в /var/log/power-btn.log (перенаправление в rc.local/nohup)
    print("%s %s" % (time.strftime("%Y-%m-%d %H:%M:%S"), msg), flush=True)


def run(cmds):
    for cmd in cmds:
        if os.path.exists(cmd):
            subprocess.call([cmd])
            return
    log("ERROR: команда не найдена: %s" % cmds)


def find_device():
    # Имя input-устройства у gpio-keys = "gpio_keys" (имя platform-устройства),
    # поэтому ищем по capabilities: бит KEY_POWER (116) в слове 3.
    word, bit = KEY_POWER // 32, KEY_POWER % 32
    for ev_dir in sorted(glob.glob("/sys/class/input/event*")):
        dev = "/dev/input/" + os.path.basename(ev_dir)
        try:
            with open(os.path.join(ev_dir, "device", "name")) as f:
                name = f.read().strip()
        except OSError:
            continue
        keycap = None
        try:
            with open(os.path.join(ev_dir, "device", "capabilities", "key")) as f:
                words = f.read().split()
            # sysfs печатает слова bitmap'а от старшего к младшему — разворачиваем
            words = words[::-1]
            if len(words) > word:
                keycap = int(words[word], 16) & (1 << bit)
        except (OSError, ValueError, IndexError):
            keycap = None
        if keycap or ("gpio" in name.lower() and keycap is None):
            log("кнопка: %s (%s, KEY_POWER=%s)" % (dev, name, bool(keycap)))
            return dev
    return None


def main():
    dev = find_device()
    if dev is None:
        log("ERROR: input-устройство кнопки не найдено (gpio-keys загружен? /dev/input/event*)")
        sys.exit(1)
    try:
        fd = os.open(dev, os.O_RDONLY)
    except OSError as e:
        log("ERROR: не открыть %s: %s" % (dev, e))
        sys.exit(1)

    log("демон запущен: short<%.1fs=reboot, long>=%.1fs=poweroff" % (SHORT_SEC, LONG_SEC))
    buf = b""
    pressed_at = None
    while True:
        ready, _, _ = select.select([fd], [], [], 0.2)
        now = time.monotonic()
        if ready:
            try:
                buf += os.read(fd, 4096)
            except OSError as e:
                log("ERROR: чтение %s: %s — выход" % (dev, e))
                sys.exit(1)
            while len(buf) >= EVENT_SIZE:
                _sec, _usec, etype, ecode, value = struct.unpack_from(EVENT_FMT, buf)
                buf = buf[EVENT_SIZE:]
                if etype != EV_KEY or ecode != KEY_POWER:
                    continue
                if value == 1 and pressed_at is None:
                    pressed_at = now
                    log("нажатие")
                elif value == 0 and pressed_at is not None:
                    held = now - pressed_at
                    pressed_at = None
                    log("отпускание после %.1fs" % held)
                    if held < SHORT_SEC:
                        log("короткое нажатие -> reboot")
                        run(REBOOT)
                    # 2..4s: ничего
        if pressed_at is not None and time.monotonic() - pressed_at >= LONG_SEC:
            log("долгое удержание (%.1fs) -> poweroff" % (time.monotonic() - pressed_at))
            pressed_at = None
            run(POWEROFF)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
