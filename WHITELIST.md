# Режим белых списков (whitelist mode)

Форк [itdoginfo/podkop](https://github.com/itdoginfo/podkop) с режимом маршрутизации
**whitelist** — для мобильного интернета, где оператор пропускает только ресурсы из
«белого списка» (белые списки РКН).

## Идея

В обычном режиме podkop заворачивает в туннель только то, что есть в списках, а всё
остальное идёт напрямую. В условиях операторского белого списка это бесполезно:
напрямую работает только разрешённое оператором.

Режим `whitelist` инвертирует логику:

- **весь трафик** идёт через VLESS-туннель (нода, чей IP входит в белый список оператора);
- ресурсы из **Exclusion-секций** (белые списки доменов и подсетей) идут **напрямую** —
  это экономит трафик туннеля и нужно для сервисов, которые не работают с VPN-IP
  (банки, Госуслуги и т.п.);
- секции `block` по-прежнему блокируют, остальные типы секций работают как раньше.

## Как это устроено внутри

1. **nftables**: вместо маркировки только адресов из `podkop_subnets` маркируется
   **весь** TCP/UDP-трафик из LAN (кроме локальных адресов `localv4`) и весь трафик
   самого роутера — всё попадает в sing-box через tproxy.
2. **DNS**: FakeIP отвечает на **все** A/AAAA-запросы (а не только на домены из списков).
   Поэтому решение «напрямую или в туннель» всегда принимается по доменному имени,
   без зависимости от сниффинга.
3. **Маршрутизация sing-box**: `route.final` указывает на первую proxy/vpn-секцию
   (в обычном режиме — `direct-out`). Правило Exclusion-секций → `direct-out`
   стоит перед `final`, как и раньше.
4. **Защита от петли**: sing-box помечает свои исходящие соединения
   `route.default_mark = 0x200000`, и nftables их не перехватывает. Дополнительно
   из маркировки исключены IP настроенных DNS-серверов.
   `default_mark` выставляется и в обычном режиме — это чинит потенциальные петли
   direct-out → tproxy и в апстриме.
5. В режиме whitelist nft-сет `podkop_subnets` не используется и не наполняется —
   большие CIDR-списки не тратят память роутера.

## Требования

- OpenWrt 24.10+, sing-box 1.12+ или [podkop-engine](https://github.com/podkop-net/podkop-engine) (рекомендуется);
- VLESS-нода (например, Marzban), IP которой доступен с мобильного интернета
  (входит в белый список оператора либо стоит «за» таким адресом);
- 25+ МБ свободной флеш-памяти.

## Какая секция для чего

Секции в podkop — это универсальные правила «туннель + условия», поэтому для
режима whitelist нужны минимум **две** секции. При чистой установке форка обе
секции (`main` и `whitelist`) уже есть в конфиге — менять тип `main` на Exclusion
не нужно: без хотя бы одной Proxy/VPN-секции туннелю некуда направлять трафик.

| Секция | Тип | Зачем | Нужны ли списки |
|---|---|---|---|
| `main` | **Proxy** (или VPN) | Хранит ключ VLESS/туннель. В режиме whitelist её туннель становится маршрутом **по умолчанию для всего трафика** | **Нет.** Списки вроде `russia_inside` / `youtube` здесь избыточны — заблокированные ресурсы и так идут в туннель. Списки нужны только если хотите пускать их в *другой* туннель или в *Block* |
| `whitelist` | **Exclusion** | Исключения: ресурсы операторского белого списка, которые идут **напрямую** | **Да.** Сюда: свои домены/подсети, удалённые списки белых списков и community-список `russia_outside` |

В LuCI секция `whitelist` отображается только при выбранном режиме
**Белый список** (`whitelist`); в режиме `default` она скрыта из списка секций,
но сохраняется в конфиге.

Если нужно заблокировать что-то на роутере (реклама, трекеры) — добавьте третью
секцию с типом **Block** и нужными списками.

## Настройка (LuCI)

1. **Settings → Routing Mode** → `Whitelist (everything via tunnel, except exclusions)`.
2. Секция с `Connection type = proxy` → ваша VLESS-ссылка на ноду из белого списка.
3. Отдельная секция с `Connection type = exclusion` — сюда белые списки:
   - **Remote Domain Lists**: `https://raw.githubusercontent.com/hxehex/russia-mobile-internet-whitelist/main/whitelist.txt`
   - **Remote Subnet Lists**: `https://raw.githubusercontent.com/hxehex/russia-mobile-internet-whitelist/main/cidrwhitelist.txt`
   - и/или свои домены/подсети, и/или community-список `russia_outside`.
4. Save & Apply.

## Настройка (UCI)

```sh
uci set podkop.settings.routing_mode='whitelist'
# DNS: главный DNS должен быть доступен НАПРЯМУЮ (через белый список оператора).
# 77.88.8.8 (Яндекс) обычно доступен; можно указать DNS оператора.
uci set podkop.settings.dns_type='udp'
uci set podkop.settings.dns_server='77.88.8.8'
uci set podkop.settings.bootstrap_dns_server='77.88.8.8'

uci set podkop.main=section
uci set podkop.main.connection_type='proxy'
uci set podkop.main.proxy_config_type='url'
uci set podkop.main.proxy_string='vless://UUID@NODE_IP:443?...'

uci set podkop.whitelist=section
uci set podkop.whitelist.connection_type='exclusion'
uci add_list podkop.whitelist.remote_domain_lists='https://raw.githubusercontent.com/hxehex/russia-mobile-internet-whitelist/main/whitelist.txt'
uci add_list podkop.whitelist.remote_subnet_lists='https://raw.githubusercontent.com/hxehex/russia-mobile-internet-whitelist/main/cidrwhitelist.txt'

uci commit podkop
/etc/init.d/podkop restart
```

## Откуда взять белые списки

| Источник | Что внутри | Куда подключать |
|---|---|---|
| [hxehex/russia-mobile-internet-whitelist](https://github.com/hxehex/russia-mobile-internet-whitelist) `whitelist.txt` | ~900 доменов (SNI), собранных сообществом | Remote Domain Lists exclusion-секции |
| там же, `ipwhitelist.txt` / `cidrwhitelist.txt` | отдельные IP / CIDR-подсети белого списка | Remote Subnet Lists exclusion-секции |
| community-список `russia_outside` (itdog allow-domains) | российские сервисы (Яндекс, VK, банки, маркетплейсы, Госуслуги) | Community Lists exclusion-секции (основной готовый список для белого режима) |
| свои списки | банки, маркетплейсы, госуслуги, которые нужны напрямую | User Domains / User Subnets |

Списки обновляются по расписанию (`update_interval`), как и остальные списки podkop.

Важно: доменные списки покрывают трафик, который резолвится через DNS роутера.
Трафик на «белые» IP без домена (приложения с зашитыми IP, собственный DoH на
клиенте) попадёт в туннель — если это нежелательно, добавьте CIDR-список
(`cidrwhitelist.txt`) в exclusion-секцию: тогда такие соединения пойдут напрямую.

Производительность: доменный список (~900 доменов) импортируется за 2–3 секунды.
Полный CIDR-список (~28 000 подсетей) на MediaTek Filogic (Cudy WR3000S)
импортируется около минуты в фоне при старте podkop и по расписанию — работе
интернета это не мешает, но до завершения фонового обновления сразу после рестарта
удалённые plain-text списки в sing-box пустые (штатное поведение podkop).

## Особенности и ограничения

- **DNS главного сервера** (`dns_server`) используется для резолва белых доменов при
  выходе напрямую — он должен быть доступен через белый список оператора
  (Яндекс DNS `77.88.8.8` обычно доступен; альтернатива — DNS оператора из DHCP WAN).
  Резолв остальных доменов происходит на стороне VLESS-сервера.
- **Если туннель упал** — работает только белый список (это и есть суть режима).
- **UDP в туннеле**: если ваша нода не поддерживает UDP, включите
  `Exclude NTP` (`exclude_ntp`), чтобы синхронизация времени шла напрямую.
- **VPN-интерфейсы** (WireGuard/AmneziaWG как outbound): их туннельные пакеты
  маркируйте `option fwmark '0x200000'` в настройках интерфейса, иначе они попадут
  обратно в sing-box.
- **IPv6** не обрабатывается (как и в оригинальном podkop).
- Весь трафик проходит через userspace sing-box — на слабых роутерах это ограничивает
  скорость (обычно 100–300 Мбит/с, для мобильного интернета достаточно).

## Проверка работы

1. С клиента: `nslookup youtube.com 192.168.1.1` → адрес из `198.18.0.0/15` (FakeIP).
2. С клиента: открыть `2ip.ru` → IP вашей VLESS-ноды (трафик идёт через туннель).
3. Белый ресурс (например, `vk.com`) открывается; в Dashboard (YACD) соединение
   видно с цепочкой `direct-out`.
4. `nft list table inet PodkopTable` — правила `mangle` маркируют весь трафик
   (счётчики растут), сет `podkop_subnets` пуст.
5. Штатная диагностика podkop (вкладка Diagnostic) должна быть зелёной.

## Отличия форка от оригинала

- Новая опция `routing_mode` (`default` | `whitelist`) в секции `settings`.
- `route.final` sing-box выбирается по режиму; всегда выставляется
  `route.default_mark = 0x200000`.
- В режиме whitelist: маркировка всего трафика в nftables, FakeIP на все A/AAAA
  (без привязки к rule_set в DNS-правиле — sing-box объединяет их по И),
  пропуск наполнения `podkop_subnets`.
- Импорт plain-text списков ускорен (~3× на больших CIDR-списках): тримминг строк
  без запуска `sed` на каждую строку.
- Пункт «Routing Mode» в LuCI (переводы EN/RU).

Всё остальное — как в апстриме: секции, списки, selector/urltest, блокировки,
mixed-proxy, диагностика.
