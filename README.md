# UAServer Free 8.5.11

Максимально оптимізований портативний локальний вебсервер для Windows (WordPress, Joomla, OpenCart, PHP): Nginx, MariaDB, PHP 8.5 / 7.4 та phpMyAdmin.
Працює стабільно й швидко як на ПК (HDD/SSD), так і на USB-флешці — незалежно від літери диска, пробілів чи кирилиці в шляху.

## Завантаження

Завжди використовуйте постійні посилання на найновіший опублікований реліз:

- **Full — повний офлайн-архів:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip
- **Online — онлайн-інсталятор:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Online.zip

## Що виправлено й оптимізовано у 8.5.11

- **Сумісність `my.ini` з MariaDB 12.1.2 та автоперевірка у CI:**
  - Видалено параметр `innodb_stats_on_metadata=OFF` (прибраний у MariaDB 11.1+ — блокував запуск 12.1.2), а також застарілий `query_cache_*`, зайві `thread_handling=pool-of-threads` та `explicit_defaults_for_timestamp`.
  - Змінено `innodb_flush_log_at_trx_commit=2` для безпечної й швидкої роботи баз на USB-флешці.
  - У GitHub Actions додано автоматичну перевірку конфігу `mysqld.exe --validate-config`.
- **Надійна зупинка MariaDB (`StopServer`):**
  - `StopServer()` тепер читає фактичний порт із `my.ini` (`ReadMysqlIniPort`), збільшує `--connect-timeout=5`, чекає відкриття TCP-порту й повторює `mysqladmin shutdown`, не чіпаючи сторонні MySQL-сервери.
  - У разі збою зупинки показує реальний рядок помилки з `logs/mysql_error.log`.
- **Виправлено зависле меню «⏳ Запуск сервера...»:**
  - Додано виклик `UpdateMenu()` при ранніх виходах зі `StartServer()` і сповіщення `TrayTip` під час першої ініціалізації MariaDB (`mariadb-install-db.exe`).
- **Попередні ключові оптимізації (8.5.10):**
  - Неблокуючий WinSock2 `ioctlsocket(FIONBIO)+select()`, таймаут Nginx `12 с` на USB / `5 с` на ПК, `ReadLogSinceOffset()` для свіжих логів, паралельна швидка зупинка (`nginx -s stop` + `mysqladmin` + PHP), `opcache.jit=disable` і кешування `WorkTmpDir`.

## Збірка

Workflow автоматично збирає `UAServer-Full.zip` і `UAServer-Online.zip` та публікує реліз: [Build UAServer packages](https://github.com/portallcomua/uaserver/actions/workflows/release.yml)
