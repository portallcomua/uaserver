# UAServer Free 8.5.9

Максимально оптимізований портативний локальний вебсервер для Windows (WordPress, Joomla, OpenCart, PHP): Nginx, MariaDB, PHP 8.5 / 7.4 та phpMyAdmin.
Працює швидко як на ПК, так і з USB-флешки — незалежно від літери диска, пробілів чи кирилиці в шляху.

## Завантаження

Завжди використовуйте постійні посилання на найновіший опублікований реліз:

- **Full — повний офлайн-архів:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip
- **Online — онлайн-інсталятор:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Online.zip

## Що оптимізовано у 8.5.9

- **Виправлено збій запуску Nginx на флешці (`CreateDirectory() ... failed: 2`):**
  - Прибрано крос-дискові шляхи `%TEMP%` (з короткими іменами `~1` на кшталт `7AEA~1`) із `nginx.conf`: Nginx використовує власну локальну папку `temp/`, а з 16 МБ RAM-буферами запити не торкаються диска.
  - Для PHP-сесій, тимчасових файлів і `opcache.file_cache` на USB додано реальну перевірку запису (`CanUseWorkTempDir`) з автоматичним fallback у `tmp\`.
- **Ще швидший запуск і робота WordPress / Joomla (ПК + USB):**
  - Увімкнено `opcache.file_cache` — усі 3 `php-cgi.exe` воркери миттєво використовують спільний бінарний кеш скомпільованих PHP-файлів без повторного парсингу після перезапуску.
  - Оптимізовано `nginx.conf` для Windows (`sendfile off`, `keepalive_timeout 65`, `keepalive_requests 1000`, `large_client_header_buffers 4 32k` — без блокування файлів при редагуванні тем і без збоїв великих cookie WP/WooCommerce).
  - У MariaDB 12 увімкнено `thread_handling=pool-of-threads`, `innodb_io_capacity=2000`, 4 I/O потоки, `skip-log-bin`, `innodb_flush_log_at_trx_commit=0`, `innodb_doublewrite=0`, `query_cache` (32M) та прибрано застарілий `skip-host-cache`.
  - Прибрано зайвий подвійний запуск `nginx -t` на чистому старті, подвійне сканування `www\` та замінено `bind()`-перевірку в циклі старту на чистий WinSock2 `connect()` (`IsTcpPortListening`) без перехоплення портів у демонів.
- **Збережено все необхідне:**
  - ЛКМ/ПКМ меню трею, перемикач PHP 7.4 / 8.5, `phpMyAdmin`, ручна перевірка автооновлень із GitHub, `UAServer-Online.exe` з лічильником швидкості та синхронізація серверів (`Флешка ↔ ПК`).

## Збірка

Workflow автоматично збирає `UAServer-Full.zip` і `UAServer-Online.zip` та публікує реліз: [Build UAServer packages](https://github.com/portallcomua/uaserver/actions/workflows/release.yml)
