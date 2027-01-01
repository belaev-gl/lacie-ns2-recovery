# Debian 12 на LaCie Network Space 2

Ядро 6.5.7-kirkwood-tld-1 (bodhi) + Debian 12 bookworm. Загрузка проверена на Netac SSD
240GB через U-Boot 2025.01 (файл `01_u-boot/u-boot-ns2-flash512-env.bin`). Rootfs Debian
в пакет не включён — он ставится стандартным debootstrap, ниже инструкция.

## Какие файлы брать

| Файл | Что это | Куда |
|---|---|---|
| `uImage-ns2-new` | Ядро 6.5.7 в формате uImage (legacy, 5.9 МБ) — zImage + DTB в одном образе, заголовок пересобран, CRC верен | раздел 10 (raw, без ФС) |
| `zImage` | То же ядро без uImage-обёртки (если нужен ручной bootz) | — |
| `ns2_patched.dtb` | Device tree `kirkwood-ns2` с правками | в uImage уже включён |
| `kernel-config-6.5.7-kirkwood` | Конфиг сборки ядра | для пересборки |
| `debian_install.txt` | Краткая инструкция по разметке/установке | — |
| `deploy_power_button.sh`, `power_button_daemon.py` | Демон кнопки питания (корректное выключение) | в rootfs |
| `nat_bridge.sh` | Пример сети: NAT/bridge для контейнеров | опционально |

Ядро собрано с принудительной командной строкой:
`CONFIG_CMDLINE="console=ttyS0,115200 root=/dev/sda2 rw rootfstype=ext3 rootwait"` —
поэтому env-образ U-Boot с «пустыми» bootargs (только console) подходит для Debian.

## Разметка диска

```
/dev/sdX1   63–4016249        extended (контейнер, как у LaCie)
/dev/sdX2   4016250–...       ext3  LABEL=rootfs   ← Debian /
/dev/sdX5   126–514079        swap
/dev/sdX6   514143–530144     (не используется)
/dev/sdX7   530208–546209     старый RAID-раздел LaCie (md0 может собраться — игнорировать)
/dev/sdX8   546273–2249099    старый rootfs (не используется)
/dev/sdX9   2249163–4000184   ext3 LABEL=var (опционально)
/dev/sdX10  4000248–4016249   RAW: uImage ядра
```

Абсолютные сектора разделов 1, 5–10 — как в `02_stock_backup/partition_table.sfdisk`;
раздел 2 расширен на весь остаток диска. U-Boot читает ядро с раздела 10
(`sata read 0x800000 3d09f8 2f47`), ядро монтирует root по LABEL=rootfs.

## Установка

```bash
DISK=/dev/sdX   # ЗАМЕНИТЕ

# 1. Разметка
sudo sfdisk $DISK < ../02_stock_backup/partition_table.sfdisk
sudo partprobe $DISK

# 2. ФС
sudo mkfs.ext3 -L rootfs ${DISK}2
sudo mkswap ${DISK}5

# 3. Rootfs Debian 12 (armel)
sudo mount ${DISK}2 /mnt
sudo debootstrap --arch=armel --foreign bookworm /mnt http://deb.debian.org/debian
#    chroot + second stage выполняется на самом NAS (ARM), либо qemu-user-static:
sudo cp /usr/bin/qemu-arm-static /mnt/usr/bin/ 2>/dev/null || true
sudo chroot /mnt /debootstrap/debootstrap --second-stage

# 4. Минимальная настройка (в chroot)
#    - /etc/fstab: root по LABEL=rootfs, swap
#    - сеть eth0 DHCP (/etc/network/interfaces), hostname
#    - пароль root задать СРАЗУ (passwd)
#    - openssh-server
#    - скопировать deploy_power_button.sh + power_button_daemon.py, запустить deploy

# 5. Ядро в раздел 10 (raw, посекторно)
sudo dd if=uImage-ns2-new of=${DISK}10 bs=512
sync
```

Собрать uImage заново (zImage + dtb, пересчёт CRC заголовка) — скрипт `build_combined.sh`
(в этом каталоге); проверка заголовка: magic `0x27051956`, hcrc совпадает,
`file uImage-ns2-new` показывает `Linux-6.5.7-kirkwood-tld-1 ... Load Address 0x008000`.

## Загрузка

1. Прошить `01_u-boot/u-boot-ns2-flash512-env.bin` (bootargs: только console).
2. Диск в NAS, питание, UART 115200: банер U-Boot 2025.01 → `bootm 0x800000`.
3. Через 1–2 минуты — приглашение входа Debian. IP смотрите на роутере (DHCP).

Важно: rootfs должен быть **ext3** (в CONFIG_CMDLINE `rootfstype=ext3`). Для ext4
пересоберите ядро с другим CONFIG_CMDLINE или используйте initrd.

## Проверено / не проверено

- Проверено: сборка uImage, загрузка ядра 6.5.7 по UART, определение диска, монтирование
  rootfs, Ethernet (mvneta). Демон кнопки питания работает: короткое нажатие =
  reboot, удержание = poweroff. Длительная стабильность: Samba пишет 2+ суток.
  Разметка проверена также на HDD 2 ТБ. Время синхронизируется скриптом при
  наличии интернета (RTC-батарейка мертва).
- Не проверено: высокая нагрузка (intensive I/O), USB-гаджеты, аппаратный watchdog.
