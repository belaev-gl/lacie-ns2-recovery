# Пошаговая прошивка LaCie Network Space 2: от загрузчика до записи образов

Полное руководство: как устроена загрузка, как прошить SPI flash, как подготовить диск
и записать образы. Все команды проверены на реальном устройстве (Kirkwood 88F6281,
SPI flash 512 КБ, штатный U-Boot 1.1.4 → новый U-Boot 2025.01).

---

## 1. Цепочка загрузки — что вообще происходит

```
ROM SoC (88F6281, на чипе, не стирается)
  │  читает первый kwb-заголовок из SPI flash по адресу 0xFFFF0000 (последние байты flash)
  ▼
U-Boot (наш: 2025.01, или штатный 1.1.4 LaCie)
  │  bootdelay=3, bootcmd → diskload:
  │  sata init && sata read 0x800000 3d09f8 2f47
  │  = прочитать 0x2f47 (12103) секторов, начиная с LBA 0x3d09f8 (4000248), в RAM 0x800000
  ▼
uImage (legacy-образ ядра в разделе 10 диска)
  │  bootm 0x800000: проверка magic 0x27051956, CRC, загрузка по 0x008000
  ▼
Kernel (2.6.31.14 штатный, или 6.5.7 kirkwood-tld-1)
  │  bootargs из env: root=/dev/sda7 (штатный) / root=/dev/sda2 (Debian, из CONFIG_CMDLINE)
  ▼
rootfs: раздел 8 (штатный RAID-member, ext3) / раздел 2 ext3 (Debian)
```

Важные следствия:

- **Ядро всегда берётся из раздела 10** (LBA 4000248, начало). Перемещать раздел 10
  нельзя — env зашивает его абсолютные номера секторов.
- Загрузка штатной ОС грузит ядро с раздела 10, а rootfs монтирует с раздела 7/8 (RAID1).
  Для Debian — root на разделе 2.
- Env лежит по смещению **0x70000** в SPI flash (блок 64 КБ), CRC32 считается от
  `0x70004` до `0x80000`. Неверный CRC → U-Boot сбросит env на дефолты.

---

## 2. Что понадобится

| Задача | Инструмент |
|---|---|
| Чтение/запись SPI flash | Программатор CH341A + flashrom, либо клипса SOP-8 |
| Консоль | USB-UART адаптер, разъём J2 на плате: **pin 3 = GND, pin 4 = VCC (не подключать!)**, 115200 8N1 |
| Диск | SATA↔USB мост или прямой SATA |
| ПО | `flashrom`, `sfdisk`, `dd`, `mkfs`, `picocom` (или `uboot_catch.sh` для захвата autoboot) |

UART-подключение: TX адаптера → RX NAS, RX → TX, GND → GND. **VCC не подключать** —
питание NAS идёт от своего БП.

---

## 3. Шаг 1 — прочитать и сохранить родной flash (обязательно)

До любых изменений. Это единственная копия штатного U-Boot с MAC вашего устройства.

```bash
# проверить, что чип опознан
sudo flashrom -p ch341a_spi
# ожидалось: Found Macronix flash chip "MX25L4005(A/C)/MX25L4006E" (512 kB, SPI)

# полный дамп
sudo flashrom -p ch341a_spi -r stock_flash_$(date +%Y%m%d).bin

# перепроверить повторным чтением
sudo flashrom -p ch341a_spi -r stock_flash_check.bin
cmp stock_flash_*.bin stock_flash_check.bin && echo "ДАМП ЦЕЛ"
```

Чип выпайвать не обязательно — клипса на 8-ногой корпус обычно работает,
но если flashrom ругается на ID, выпаять надёжнее.

**Что в дампе:** U-Boot 1.1.4 в начале, env по 0x70000 (bootargs, ethaddr, diskload).
Этот файл — ваш путь отката; никому не публикуйте (содержит MAC).

---

## 4. Шаг 2 — прошить новый U-Boot

### 4.1. Подготовить образ

В `01_u-boot/` три варианта:

| Файл | Для чего |
|---|---|
| `u-boot-ns2-flash512-stockbootargs.bin` | Штатная ОС (bootargs `root=/dev/sda7 ...`) |
| `u-boot-ns2-flash512-env.bin` | Debian (bootargs только console; root задаёт ядро) |
| `u-boot-2025.01-netspace-v2.kwb` | Голый образ без env — для kwboot/прошивки из U-Boot |

В обоих 512-КБ образах MAC — заглушка `00:D0:4B:00:00:00`. **Замените на свой** (с шильдика):

```bash
python3 - <<'EOF'
import zlib, struct
fn   = "u-boot-ns2-flash512-stockbootargs.bin"
new  = b"00:D0:4B:XX:XX:XX"        # ← MAC вашего NAS
d = bytearray(open(fn, "rb").read())
i = d.find(b"00:D0:4B:00:00:00"); assert i >= 0 and len(new) == 17
d[i:i+17] = new
crc = zlib.crc32(bytes(d[0x70004:0x80000])) & 0xffffffff
d[0x70000:0x70004] = struct.pack(">I", crc)
open(fn, "wb").write(d)
print("OK, env crc=%#010x" % crc)
EOF
```

Формула CRC проверена на заводском образе: пересчитанный CRC совпал с записанным.

### 4.2. Записать через flashrom

```bash
sudo flashrom -p ch341a_spi -w u-boot-ns2-flash512-stockbootargs.bin
# ожидалось: Erase/write done from 0 to 7ffff
# flashrom сам верифицирует: Verifying flash... VERIFIED.

# независимая перепроверка
sudo flashrom -p ch341a_spi -r written.bin
cmp written.bin u-boot-ns2-flash512-stockbootargs.bin && echo "ЗАПИСЬ ЦЕЛА"
```

Правила, выведенные из реального инцидента: перед записью сверить SHA256 образа;
первый байт должен быть `0x5a` (magic Kirkwood Boot Image); после записи — всегда
перечитать и сравнить. Битый kwb-заголовок = тишина на UART, устройство «мертвое».

### 4.3. Альтернатива без программатора (через UART)

**Вариант A — из штатного U-Boot 1.1.4:** загрузить образ в RAM по UART
(picomoc/Y-модем, `loady 0x1000000`) или TFTP, затем:

```
protect off all
sf probe 0
sf erase 0 0x80000
sf write 0x1000000 0 0x80000
```

**Вариант B — kwboot** (грузит U-Boot в RAM, во flash не пишет; удобно проверить сборку):

```bash
kwboot -t -B 115200 /dev/ttyUSB0 -b u-boot-2025.01-netspace-v2.kwb
```

**Захват autoboot штатного U-Boot** без `uboot_catch.sh` неудобен: промпт появляется
и теряется. Скрипт шлёт пробел+Ctrl-C непрерывно до «Hit any key» / «Marvell>>»:

```bash
bash 01_u-boot/uboot_catch.sh /dev/ttyUSB0 115200
# подать питание NAS, дождаться "[+] ПОЙМАНО", затем picocom
```

---

## 5. Шаг 3 — проверка загрузчика

Подключить UART, подать питание. Ожидается:

```
U-Boot 2025.01 (Dec 18 2026 - 13:48:48 +0300) NS v2
Soc: Kirkwood 88F6281_A1
DRAM:  256 MiB
Flash: 512 KiB
...
Hit any key to stop autoboot:  3
```

В промпте:

```
Marvell>> printenv      # проверить ethaddr, bootargs, bootcmd, diskload
Marvell>> sata init
Marvell>> run diskload  # читает uImage раздела 10 в 0x800000
Marvell>> bootm 0x800000
```

Если `egiga0 no link` / «no lump receive» — нет кабеля сети или в flash остался
штатный загрузчик; это нормально до загрузчика с правильным env.

---

## 6. Разметка диска — подробно

### 6.1. Оригинальная таблица (MBR, сектора по 512 байт)

Насколько бы велик ни был диск, **системная область всегда занимает те же абсолютные
сектора 63–4016249** (≈2 ГБ). Меняется только размер раздела данных (sda2), растянутого
на остаток.

```
Устройство  Начало     Конец      Секторов  Размер   Тип    Содержимое
sda1        63         4016187    4016187   1.9G     05     Extended (контейнер)
sda2        4016250    конец      до диска  ~данные  83     XFS v4 — /shares
sda5        126        514079     513954    251M     82     Swap (логический)
sda6        514143     530144     16002     7.8M     83     (не используется)
sda7        530208     546209     16002     7.8M     fd     RAID1-нога boot/root-скелет
sda8        546273     2249099    1702827   831.5M   fd     RAID1-нога — полный rootfs
sda9        2249163    4000184    1751022   855M     83     ext3 — /var, snaps, unicorn.db
sda10       4000248    4016249    16002     7.8M     83     RAW — uImage ядра
```

### 6.2. Что здесь непонятного и почему так

1. **sda5–sda10 — логические разделы внутри extended sda1.** MBR хранит всего 4 записи;
   разделы 5–10 описаны в расширенной таблице разделов (EBR-цепочка): каждая запись EBR
   указывает на следующий logical-раздел и на следующую точку EBR. Поэтому `fdisk`
   предупреждает «Элементы таблицы разделов упорядочены не так, как на диске» — это норма,
   так и было на заводе.

2. **Почему sda5 начинается с сектора 126, а не сразу после sda1 (63).** Раздел 5 —
   внутри extended, его начало 126 лежит внутри контейнера sda1 (63–4016187). Абсолютные
   номера в sfdisk всегда от начала всего диска, не от начала контейнера.

3. **Тип fd (0xfd) у sda7/sda8** — «Linux raid autodetect». Это RAID1- legs штатной ОС;
   на 1-bay NAS вторая нога «faulty removed» — так и должно быть, `mdadm --examine`
   это подтверждает. Не удаляйте и не пересоздавайте — ядро штатной ОС собирает md0.

4. **sda10 — не файловая система, а raw.** Tуда пишется uImage `dd`-ом посекторно.
   env-образ U-Boot читает его жёстко по LBA 4000248.

5. **Раздел данных XFS — только версия 4 без CRC.** Штатное ядро (2010–2015) не умеет
   XFS v5: «Superblock has unknown features». Флагная строка ниже обязательна.

### 6.3. Создать разметку заново

```bash
DISK=/dev/sdX   # ЗАМЕНИТЬ! Ошибка здесь сотрёт чужой диск
lsblk -o NAME,SIZE,MODEL   # проверить, что это он

# готовый файл 02_stock_backup/partition_table.sfdisk содержит плейсхолдер /dev/sdX.
# заменить его на имя своего диска и подать в sfdisk:
sed "s|/dev/sdX|$DISK|g" 02_stock_backup/partition_table.sfdisk | sudo sfdisk $DISK
sudo partprobe $DISK
sudo sfdisk -d $DISK   # сверить вывод с таблицей выше
```

Содержимое `partition_table.sfdisk` (для 1 ТБ диска; для большего — у sda2
увеличить size на остаток):

```
label: dos
label-id: 0xdc3b70aa
unit: sectors
sector-size: 512
/dev/sdX1 : start=          63, size=     4016187, type=5
/dev/sdX2 : start=     4016250, size=  1949503815, type=83
/dev/sdX5 : start=         126, size=      513954, type=82
/dev/sdX6 : start=      514143, size=       16002, type=83
/dev/sdX7 : start=      530208, size=       16002, type=fd
/dev/sdX8 : start=      546273, size=     1702827, type=fd
/dev/sdX9 : start=     2249163, size=     1751022, type=83
/dev/sdX10: start=     4000248, size=       16002, type=83
```

Готовый файл лежит в `02_stock_backup/partition_table.sfdisk` (для 1 ТБ диска;
для большего — у sda2 увеличить size на остаток). Первый сектор такой таблицы
побайтно совпадает с оригинальным MBR заводского диска (проверено `cmp`).

### 6.4. ФС разделов

```bash
# ШТАТНАЯ ОС:
sudo mkfs.ext3 -F /dev/${DISK}9
# sda7/sda8 — не форматировать! В них уже лежит готовый rootfs из образа.
sudo mkswap /dev/${DISK}5

# Данные — XFS v4 без CRC:
sudo mkfs.xfs -f -m crc=0,finobt=0,rmapbt=0,reflink=0 \
     -n ftype=0 -b 4096 -s 512 -l 128m /dev/${DISK}2
# Проверяется: xfs_info /dev/sdX2 → inobtsize ... versionnum c flags V4,
# features_incompat=0. На старом ядре mount без -o crc=1 пройдёт.

# DEBIAN:
sudo mkfs.ext3 -L rootfs /dev/${DISK}2      # root=/dev/sda2 rw
sudo mkswap /dev/${DISK}5
```

---

## 7. Шаг 4 — записать образы

### 7.1. Штатная ОС (из релиза v1.0)

```bash
DISK=/dev/sdX
# из GitHub Releases скачать sdc8_rootfs.img и sdc9_snaps.img, затем:
sudo dd if=sdc8_rootfs.img  of=/dev/${DISK}8  bs=1M status=progress   # ровно размер раздела
sudo dd if=sdc9_snaps.img   of=/dev/${DISK}9  bs=1M status=progress   # 430M в раздел 855M
sudo dd if=sdc10_kernel.img of=/dev/${DISK}10 bs=1M status=progress   # из репозитория
sync

# сверка: образ rootfs = ровно 871847424 байт = размер раздела 8, влезает целиком.
# Проще всего сверить SHA256 записанного против SHA256SUMS из репозитория:
sudo dd if=/dev/${DISK}10 bs=1M count=8 | sha256sum
```

Заметки:
- `sdc10_kernel.img` (7.9 МБ = 16002 секторов × 512 Б + хвост) — это штатное ядро
  2.6.31.14 в uImage (проверяется `file`: «u-boot legacy uImage ... 2.6.31.14-svn6790»).
- После записи разделов 7/8 mdadm-метаданные уже в образе — `mdadm --examine` покажет
  корректные superblock (одноногий RAID — норма).

### 7.2. Debian (свои образы не нужны — ставится debootstrap)

```bash
# разметка и ФС — по 6.3/6.4 (ext3 LABEL=rootfs на sda2)
sudo mount /dev/${DISK}2 /mnt
sudo debootstrap --arch=armel --foreign bookworm /mnt http://deb.debian.org/debian
# second stage на самом NAS (или qemu-arm-static), пароль root СРАЗУ задать
# eth0 DHCP, openssh-server

# ядро 6.5.7 (uImage = zImage + kirkwood-ns2.dtb, из 03_debian/):
sudo dd if=uImage-ns2-new of=/dev/${DISK}10 bs=512
sync

# проверка заголовка uImage (magic и CRC):
file uImage-ns2-new
# ожидалось: u-boot legacy uImage, Linux-6.5.7-kirkwood-tld-1, ... Load Address 0x008000
```

Пересборка uImage, если нужно (zImage + dtb в один образ): `03_debian/build_combined.sh`
(логика: payload = zImage+dtb, заголовок uImage с пересчитанными ih_size, data CRC,
header CRC; magic 0x27051956).

---

## 8. Шаг 5 — сборка и первый запуск

1. Диск в NAS (SATA), сетевой кабель, питание.
2. UART подключён (или нет — тогда IP смотреть на роутере, DHCP).
3. Включить и ждать **2–5 минут** (Kirkwood медленный; штатная ОС ещё крутит
   mdadm/RAID-сборку и unicorn).
4. Проверки:

```bash
ping <ip>
# штатная ОС:
curl -I http://<ip>/            # 200, панель LaCie Dashboard (только http!)
smbclient -L //<ip> -U admin --option='client min protocol=NT1'
# Debian:
ssh root@<ip>
```

5. **Сразу сменить пароль** admin (в stock-образах он `admin`/`admin123` — это
   временный пароль, вшитый нами; публичные образы его не скрывают).

---

## 9. Диагностика и откат

| Симптом | Причина / действие |
|---|---|
| Тишина на UART после прошивки | Битый kwb-заголовок → перепрошить программатором; первый байт образа должен быть `0x5a` |
| `*** ERROR: ethaddr not set`, env не грузится | Неверный CRC env → пересчитать (см. 4.1) |
| Штатная ОС: API 500 (369 байт) | unicorn не стартает — см. `02_stock_os_fixes.md` |
| XFS не монтируется «unknown features» | Раздел создан как v5 → пересоздать с `-m crc=0` |
| NAS не получает IP | Проверить MAC: он может быть заглушкой `00:D0:4B:00:00:00` |
| Всё сломано | Записать обратно `stock_flash_*.bin` из шага 3: `sudo flashrom -p ch341a_spi -w stock_flash_YYYYMMDD.bin` |

Полный чеклист «проверено/не проверено» — `03_checklist.md`.
