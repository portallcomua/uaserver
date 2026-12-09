# UAServer Free 8.5.8

Максимально оптимізований портативний локальний вебсервер для Windows (WordPress, Joomla, OpenCart, PHP): Nginx, MariaDB, PHP 8.5 / 7.4 та phpMyAdmin.
Працює швидко як на ПК, так і з USB-флешки — незалежно від літери диска, пробілів чи кирилиці в шляху.

## Завантаження

Завжди використовуйте постійні посилання на найновіший опублікований реліз:

- **Full — повний офлайн-архів:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip
- **Online — онлайн-інсталятор:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Online.zip

## Що оптимізовано у 8.5.8

- **Максимальна швидкість WordPress / Joomla та мінімум затримок на USB-флешці:**
  - Пул PHP FastCGI збільшено до **4 воркерів** із `fastcgi_next_upstream` (прибрано черги й зависання WP Admin, REST API та `wp-cron.php` loopback), розширено `realpath_cache_size = 8192K`, `opcache` (192M / 32531 файл) і додано `exif`.
  - У MariaDB 12 увімкнено `skip-log-bin`, `innodb_flush_log_at_trx_commit=0`, `innodb_doublewrite=0`, `innodb_stats_on_metadata=OFF`, `query_cache` (32M), `innodb_log_file_size=16M` та `skip-host-cache`.
  - На USB-флешці тимчасові файли PHP-сесій, завантажень, `tmpdir` MariaDB і буфери Nginx автоматично виносяться у швидкий `%TEMP%` комп’ютера (із прибиранням при зупинці), залишаючи сайти `www\` і бази `bin\mysql\data\` на флешці.
  - У Nginx вимкнено зайве `gzip`-стиснення на `localhost` та `open_file_cache` (ніякого блокування файлів при редагуванні тем і плагінів).
- **Швидкий холодний старт і чистий код без зайвого баласту:**
  - Пошук процесів переведено з повільного WMI на прямий Win32 API (`~2 мс`), а перевірку готовності MariaDB — з запуску `mysql.exe` на миттєвий WinSock2 handshake (`< 1 мс`).
  - Видалено фонові HTTP-запити на старті (`RefreshRemoteContentBg` та фонову перевірку оновлень), рекламні заглушки, непотрібні локалі/тести/PDB із PHP, MariaDB та phpMyAdmin (~у кілька разів менше дрібних файлів при розпакуванні).
- **Збережено все необхідне:**
  - ЛКМ/ПКМ меню трею, перемикач PHP 7.4 / 8.5, `phpMyAdmin`, ручна перевірка автооновлень із GitHub, `UAServer-Online.exe` з лічильником швидкості та синхронізація серверів (`Флешка ↔ ПК`).

## Збірка

Workflow автоматично збирає `UAServer-Full.zip` і `UAServer-Online.zip` та публікує реліз: [Build UAServer packages](https://github.com/portallcomua/uaserver/actions/workflows/release.yml)
