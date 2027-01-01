#!/bin/bash
# Ловля автобута U-Boot: TX забивается ' '+Ctrl-C, пока NAS грузится.
# Хаммер НЕ останавливается на баннере — бьёт до «Hit any key» / промпта,
# чтобы autoboot реально остановился. Порт освобождается только после этого.
#
# Порядок:
#   1. Закрой picocom/minicom — порт должен быть свободен.
#   2. Запусти:  bash uboot_catch.sh [/dev/ttyUSB0] [115200]
#   3. Подай питание NAS С ЗАЖАТОЙ КНОПКОЙ.
#   4. Дождись "[+] ПОЙМАНО" — хаммер убит, порт свободен.
#   5. picocom -b 115200 /dev/ttyUSB0  →  сразу Enter, если промпт не сам.
#
# Опции env:
#   CATCH_TIMEOUT=180   макс. ожидание, сек (default 180)
#   CATCH_LOG=файл      лог захвата (default uboot_catch_<ts>.log)

set -euo pipefail
PORT="${1:-/dev/ttyUSB0}"
BAUD="${2:-115200}"
export PORT BAUD
export CATCH_TIMEOUT="${CATCH_TIMEOUT:-180}"
export CATCH_LOG="${CATCH_LOG:-uboot_catch_$(date +%Y%m%d_%H%M%S).log}"

exec python3 -u - <<'PY'
import os, re, sys, time
import serial

port = os.environ["PORT"]
baud = int(os.environ["BAUD"])
timeout = float(os.environ["CATCH_TIMEOUT"])
logpath = os.environ["CATCH_LOG"]

# Стоп-паттерны: только когда U-Boot реально ждёт ввода / уже в промпте.
# Баннер сознательно НЕ в списке — иначе хаммер умрёт до autoboot.
STOP = re.compile(
    rb"Hit any key|Marvell>>|U-Boot>|autoboot:|Stop autoboot",
    re.I,
)
# Инфо: что вообще увидели (для отчёта)
INFO = re.compile(
    rb"ASTON_NS|Hold rear button|Bad Magic|Waiting for LUMP|DRAM Total size",
    re.I,
)

try:
    ser = serial.Serial(
        port=port,
        baudrate=baud,
        bytesize=serial.EIGHTBITS,
        parity=serial.PARITY_NONE,
        stopbits=serial.STOPBITS_ONE,
        timeout=0.05,
        write_timeout=1,
        exclusive=True,
    )
except (serial.SerialException, OSError) as e:
    sys.exit(f"[!] не открыть {port}: {e}\n    (закрыт ли picocom/minicom?)")

print(f"[*] {port} @ {baud} — хаммер: ' '+Ctrl-C до промпта (timeout={timeout:.0f}s)")
print("[*] Подавай питание NAS С ЗАЖАТОЙ КНОПКОЙ.")
print(f"[*] Лог: {logpath}", flush=True)

payload = b" \x03"
buf = bytearray()
caught = False
start = time.monotonic()
nbytes = 0
last_rx = start
last_tx = 0.0
saw_info = False

try:
    with open(logpath, "wb") as log:
        while True:
            now = time.monotonic()
            elapsed = now - start
            if elapsed >= timeout:
                print(f"\n[!] таймаут {timeout:.0f}s — стоп-пропт не пойман", flush=True)
                tail = bytes(buf[-500:])
                if tail:
                    sys.stdout.buffer.write(tail)
                    sys.stdout.buffer.flush()
                    print(flush=True)
                if saw_info:
                    print("[*] Вывод U-Boot был, но до «Hit any key»/промпта не дошли.", flush=True)
                break

            # Хаммер: пишем чаще, чем читаем — autoboot увидит символ в буфере
            if now - last_tx >= 0.005:
                try:
                    ser.write(payload)
                    ser.flush()
                    last_tx = now
                except (serial.SerialException, OSError) as e:
                    print(f"\n[!] ошибка записи (хаммер): {e}", flush=True)
                    break

            try:
                chunk = ser.read(256)
            except (serial.SerialException, OSError) as e:
                print(f"\n[!] ошибка чтения: {e}", flush=True)
                break

            if not chunk:
                continue

            nbytes += len(chunk)
            last_rx = time.monotonic()
            buf.extend(chunk)
            log.write(chunk)
            log.flush()
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()

            if not saw_info and INFO.search(bytes(buf)):
                saw_info = True

            # Стоп ТОЛЬКО на вводе/промпте — хаммер до этого не выключаем
            if STOP.search(bytes(buf)):
                # Немного дочитать хвост (остаток строки промпта)
                t_end = time.monotonic() + 0.4
                while time.monotonic() < t_end:
                    extra = ser.read(4096)
                    if extra:
                        buf.extend(extra)
                        log.write(extra)
                        log.flush()
                        sys.stdout.buffer.write(extra)
                        sys.stdout.buffer.flush()
                caught = True
                print(flush=True)
                print(f"[+] ПОЙМАНО за {elapsed:.1f}s ({nbytes} байт)", flush=True)
                break

            if len(buf) > 8192:
                del buf[:-1024]
finally:
    try:
        ser.close()
    except Exception:
        pass

if caught:
    print("[+] Хаммер остановлен. Порт свободен.", flush=True)
    print(f"[+] Лог: {logpath}", flush=True)
    print(f"[+] Дальше:  picocom -b {baud} {port}", flush=True)
    print("    (промпт Marvell>> должен ждать; если autoboot:3 — жми Enter)", flush=True)
    sys.exit(0)

sys.exit(1)
PY
