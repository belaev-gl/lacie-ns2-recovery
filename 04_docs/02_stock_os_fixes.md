# Правки штатной ОС (NAS OS 2.2.12.2)

Все правки выполняются на смонтированном разделе 9 (`/snaps/00/`) и разделе 8 (rootfs).
Перед каждой правкой — копия файла, после — проверка запуска.

## 1. Сброс пароля admin

Пароль администратора неизвестен (заводской хеш не подобран). Прописаны хеши нового пароля
в трёх местах (значения хешей здесь не приводятся — задайте свой пароль):

| Файл | Что правится |
|---|---|
| `snaps/00/etc/unicorn.db` | таблица `local_users`: password_md5, password_sha1, password_md5_crypt, password_des_crypt, password_nthash, password_lmhash |
| `snaps/00/etc/shadow` | записи `admin` и `root` (md5-crypt) |
| `snaps/00/etc/samba/private/smbpasswd` | NT- и LM-хеши пользователя admin |

Проверка: вход в веб-интерфейс, SMB, консоль UART (root).

## 2. Crash-loop unicorn

Бэкенд падал при старте из-за двух ошибок окружения:

1. UPnP port mapping: `Miniupnpc Unknown Error`
   Файл `/usr/lib/python2.6/site-packages/unicorn/network/port_mapping/__init__.py` (~стр. 441).
   Вызов `upnp.externalipaddress()` обёрнут в try/except с откатом на 127.0.0.1.

2. Bonjour/avahi: `ValueError: Unable to guess signature from an empty list`
   Файл `/usr/lib/python2.6/site-packages/unicorn/network/bonjour/__init__.py`.
   `refresh()` отключён (сразу возвращается) — обнаружение по Bonjour не работает,
   остальное не затронуто.

Проверка: unicorn стартует и не перезапускается циклически, `/api/external/1.0/system_info` = 200.

## 3. Время

RTC-батарейка мертва, после обесточивания часы сбрасываются. Время задано вручную
(`date -s`), рекомендуется NTP.

## Известные ограничения после правок

- Веб-панель: часть GWT-ресурсов отдаёт 404, интерфейс при этом работает.
- UPnP port mapping не работает (роутер не поддерживает) — только ручная проброска портов.
- Bonjour/avahi отключён.
- HTTPS: TLS 1.0 и просроченный сертификат — только http.

## Правка unicorn.db — предупреждение

Прямой `UPDATE volumes` (поля size/used/available) после смены диска привёл к тому,
что unicorn перестал стартовать. Причина до конца не выявлена; откат БД из бэкапа вернул
работоспособность. Меняйте БД только с резервной копией и по одному полю за раз.
