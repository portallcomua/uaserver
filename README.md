# UAServer Free 8.5.12

Максимально оптимізований портативний локальний вебсервер для Windows (WordPress, Joomla, OpenCart, PHP): Nginx, MariaDB, PHP 8.5 / 7.4 та phpMyAdmin.
Працює стабільно й швидко як на ПК (HDD/SSD), так і на USB-флешці — незалежно від літери диска, пробілів чи кирилиці в шляху.

## Завантаження

Завжди використовуйте постійні посилання на найновіший опублікований реліз:

- **Full — повний офлайн-архів:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip
- **Online — онлайн-інсталятор:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Online.zip

## Що виправлено й оптимізовано у 8.5.12

- **100% зупинка всіх процесів (`php-cgi.exe`, `nginx.exe`, `mysqld.exe`) при виході:**
  - Додано **Windows Job Object (`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`)** для `php-cgi.exe` та `nginx.exe` — тепер навіть при аварійному завершенні чи знятті `UAServer.exe` через Диспетчер завдань Windows сама миттєво завершує всі дочірні процеси PHP і Nginx (без блокування `.dll`-файлів при оновленні). MariaDB спеціально НЕ додано в Job Object, щоб бази завжди закривались штатно.
  - `StopServer()` і `HasRunningLocalProcesses()` переведено на **єдиний безумовний знімок `BaseDir\bin`** (без пропусків через вільний порт `9000` і з охопленням обох папок `php85` та `php74`), із примусовим `taskkill /F /T /PID` для завислих PHP/Nginx та контрольним фінальним проходом перед виходом.
- **Зі збірки для користувачів прибрано `UAServer.ahk`** (у `UAServer-Full.zip` потрапляє лише скомпільований `UAServer.exe`).
- **Попередні виправлення (8.5.11):**
  - Сумісність `my.ini` з MariaDB 12.1.2 (прибрано `innodb_stats_on_metadata=OFF`, `query_cache_*`, `thread_handling`, `explicit_defaults_for_timestamp`; `innodb_flush_log_at_trx_commit=2`), перевірка `mysqld.exe --help --verbose` у CI з таймаутом 20 с, таймаути на завантаження в GitHub Actions, визначення порту MariaDB з `my.ini` та виправлення завислого меню трею.

## Збірка

Workflow автоматично збирає `UAServer-Full.zip` і `UAServer-Online.zip` та публікує реліз: [Build UAServer packages](https://github.com/portallcomua/uaserver/actions/workflows/release.yml)
