# U-Boot 2025.01 для LaCie Network Space 2

Замена штатного U-Boot 1.1.4 (2009 г.) на mainline U-Boot 2025.01. Сборка от 18.12.2026,
конфиг `netspace_v2`, заголовок Kirkwood Boot Image (kwbimage) уже встроен — файлы готовы
к записи во flash без дополнительной обработки.

## Версии чипов (проверено на них)

| Микросхема | Как опознана | Объём | Программатор |
|---|---|---|---|
| Macronix **MX25L4005(A/C) / MX25L4006E** | `flashrom`: `Found Macronix flash chip "MX25L4005(A/C)/MX25L4006E" (512 kB, SPI) on ch341a_spi` | 512 КБ | CH341A (`ch341a_spi`) |

Такой же объём подтверждён штатным загрузчиком: `[512kB@f8000000] Flash: 512 kB`.
Программирование выполнялось напрямую на чипе (программатор), не из работающей системы.
Внимание: flashrom помечает операции WP для этой микросхемы как UNTESTED — чтение,
стирание и запись при этом отработали и верифицировались.

## Какие файлы брать

| Файл | Что это | Когда брать |
|---|---|---|
| `u-boot-ns2-flash512-stockbootargs.bin` | **Полный образ SPI flash 512 КБ**: U-Boot 2025.01 + env с **штатными** bootargs (`root=/dev/sda7 ro reset=0 productType=ASTON_KW`) | Для загрузки **штатной ОС LaCie**. Рекомендуемый вариант по умолчанию |
| `u-boot-ns2-flash512-env.bin` | То же, но env с bootargs только `console=ttyS0,115200` (root задаётся ядром через CONFIG_CMDLINE) | Для **Debian** (ядро с принудительной командной строкой) |
| `u-boot-2025.01-netspace-v2.kwb` | «Голый» образ U-Boot с kwb-заголовком, 347 КБ, без env | Для прошивки из U-Boot (`loady`/`tftp` + `sf`) или kwboot |
| `uboot_catch.sh` | Скрипт захвата autoboot по UART: шлёт пробел+Ctrl-C в порт, пока U-Boot не дойдёт до «Hit any key» / промпта | Для отладки загрузки через UART (без него промпт легко терять) |

Env в обоих 512К-образах одинаковая, отличается только `bootargs`:

```
bootcmd=if run diskload; then bootm 0x800000; fi
diskload=sata init && sata read 0x800000 3d09f8 2f47
bootdelay=3
ethaddr=00:D0:4B:00:00:00    ← ЗАГЛУШКА, замените на MAC своего устройства (см. ниже)
```

`diskload` читает ядро с LBA 4000248 (`0x3d09f8`), 12103 секторов — это раздел 10 диска
(начало 4000248), длина ~5.9 МБ. То есть U-Boot грузит uImage из **раздела 10**.

Важно: в образах ethaddr заменён на заглушку `00:D0:4B:00:00:00` (MAC устройства-донора
не публикуется). **Перед прошивкой замените его на MAC с наклейки вашего NAS**
(см. «Правка MAC» ниже), иначе сеть может не работать.

## Как залить новые U-Boot

### Способ 1. Программатор CH341A + flashrom (проверено)

Нужен программатор CH341A с адаптером SOP-8 (чип выпаян или клипса на микросхему).

```bash
# 1. Считать и сохранить текущий flash (ОБЯЗАТЕЛЬНО, это ваша резервная копия)
sudo flashrom -p ch341a_spi -r flash_backup_$(date +%Y%m%d).bin

# 2. Проверить, что чип опознан как MX25L4005A/C или MX25L4006E, 512 КБ
sudo flashrom -p ch341a_spi

# 3. Записать выбранный образ
sudo flashrom -p ch341a_spi -w u-boot-ns2-flash512-stockbootargs.bin

# 4. Верификация (flashrom делает сам в конце записи, но перечитайте ещё раз)
sudo flashrom -p ch341a_spi -r flash_verify.bin
cmp flash_verify.bin u-boot-ns2-flash512-stockbootargs.bin && echo OK
```

Результат в нашем случае: `Erase/write done from 0 to 7ffff`, `Verifying flash... VERIFIED.`,
повторное чтение совпало с записанным образом побайтно.

### Способ 2. Из работающего U-Boot через UART (без программатора)

Если у вас ещё жив штатный U-Boot 1.1.4 — он умеет писать в SPI flash (`sflash`/`sf`).
Сначала загрузите образ в RAM по UART (Y-модем в picocom: `loady 0x1000000`, скорость лучше
снизить до 115200 — стабильнее) или по TFTP, затем:

```
# в промпте U-Boot 1.1.4 (Marvell>>)
protect off all
sf probe 0
sf erase 0 0x80000
sf write 0x1000000 0 0x80000
sf verify 0x1000000 0 0x80000      # если команда есть; иначе sflash read и сравнить
```

Либо kwboot-вариант: `kwboot -t -B 115200 /dev/ttyUSB0 -b u-boot-2025.01-netspace-v2.kwb`
загрузит новый U-Boot в RAM поверх штатного (временная загрузка, во flash не пишет) —
удобно проверить сборку до прошивки. В нашем проекте kwboot-захват autoboot выполнялся
скриптом `uboot_catch.sh` (хаммер пробелом+Ctrl-C до приглашения), см. 04_docs.

### Способ 3. Через recovery-окно штатного U-Boot (LUMP)

Штатный загрузчик при подаче питания печатает `Waiting for LUMP (0)` — через это окно
LaCie шьёт обновления штатными средствами. Для нашего U-Boot не использовался, способ
не проверялся.

## Проверка после прошивки

1. Подключите UART (115200 8N1), подайте питание.
2. Должен появиться банер нового U-Boot:
   `U-Boot 2025.01 (Dec 18 2026 - 13:48:48 +0300) NS v2`
3. `printenv` — проверить `bootargs`, `bootcmd`, `diskload`, `ethaddr`.
4. `sata init && run diskload && bootm` — ручная загрузка ядра с раздела 10.
5. Для Debian env-файла: убедиться, что ядро содержит CONFIG_CMDLINE (см. 03_debian).

## Правка MAC-адреса в образе

MAC хранится в env-блоке (смещение `0x70000`, 64 КБ) открытым текстом. При замене нужно
пересчитать CRC32 заголовка env, иначе U-Boot сочтёт env повреждённым и уйдёт на дефолты.

```bash
python3 - <<'EOF'
import zlib, struct
fn   = "u-boot-ns2-flash512-stockbootargs.bin"   # или env.bin
new  = b"00:D0:4B:XX:XX:XX"                      # MAC с шильдика вашего NAS, 17 символов
d = bytearray(open(fn, "rb").read())
old = b"00:D0:4B:00:00:00"
i = d.find(old); assert i >= 0 and len(new) == 17
d[i:i+17] = new
crc = zlib.crc32(bytes(d[0x70004:0x80000])) & 0xffffffff
d[0x70000:0x70004] = struct.pack(">I", crc)
open(fn, "wb").write(d)
print("ethaddr ->", new.decode(), "env crc=%#010x" % crc)
EOF
```

Формула CRC (crc32 от `0x70004` до `0x80000`) проверена на заводском образе:
посчитанный CRC совпал с записанным.

## Откат

Запишите обратно сохранённый `flash_backup_*.bin` (способ 1). Штатный U-Boot 1.1.4
объёмом 512 КБ полностью восстанавливается из этой копии. Откат проверен — после
записи старого образа NAS снова грузился штатной ОС.
