# UAServer Free 8.5.5

Портативний локальний вебсервер для Windows: Nginx, MariaDB, PHP 8.5 / 7.4 та phpMyAdmin.
Повністю готовий до перенесення між ПК та запуску безпосередньо з USB-флешки — незалежно від літери диска, пробілів чи кирилиці в шляху.

## Завантаження

Завжди використовуйте постійні посилання на найновіший опублікований реліз:

- **Full — повний офлайн-архів:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip
- **Online — онлайн-інсталятор:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Online.zip

## Що нового у 8.5.5

- **Надійний запуск і зупинка MariaDB:**
  - Додано коректну обробку завершення роботи Windows (`OnExit`, `WM_QUERYENDSESSION`, `WM_ENDSESSION`), щоб MariaDB не зазнавала аварійного завершення та не запускала crash recovery.
  - Збільшено час очікування штатного скидання буферів InnoDB на повільних USB-флешках (до 30 с) та додано `--protocol=tcp` для `mysqladmin`.
  - Конфігурація `my.ini` тепер записується **до** ініціалізації `mariadb-install-db.exe`, а частково створена порожня папка `data` автоматично очищується у разі збою.
  - `pid-file` винесено в `logs/mysqld.pid`, виключено несумісні змінні MariaDB 12, а також додано миттєве виявлення падіння процесу під час старту з показом помилки з `logs/mysql_error.log`.
- **100% портативність шляхів (флешки, кирилиця, пробіли, різні диски):**
  - Nginx працює з відносними шляхами від `bin\nginx` (`-p . -c conf/nginx.conf`), тому коректно запускається навіть у папках із кирилицею та пробілами на будь-якому носії (NTFS/exFAT/FAT32).
  - PHP та MariaDB використовують 8.3 ASCII short-paths або відносні шляхи, а також портативні `upload_tmp_dir`, `sys_temp_dir` та `app/cacert.pem` (SSL для cURL/OpenSSL).
  - Автоматична перевірка й адаптація вільних портів (якщо порт 80, 9000 або 3306 зайнятий іншою програмою на іншому ПК).
  - При запуску зі знімного носія (флешки) програма не засмічує робочий стіл чужого ПК автоматичними ярликами (ярлик можна створити вручну з меню трею).
- **Максимальна швидкість:**
  - Пул із 4 процесів `php-cgi.exe` за `nginx upstream (least_conn)` із `PHP_FCGI_MAX_REQUESTS=10000` та фоновим watchdog-перезапуском (без помилок 502 після 500 запитів).
  - Виправлено `php.ini` для PHP 7.4 (`extension=gd2`, `zend_extension=opcache`, `Europe/Kiev`) та PHP 8.5 (без застарілого `~E_STRICT`), увімкнено `realpath_cache_size=4096K` і `opcache.revalidate_freq=2`.
  - У Nginx увімкнено `gzip`, `tcp_nopush`, `tcp_nodelay`, вимкнено зайвий `access_log` на флешку та додано підтримку красивих URL (clean URLs) для сайтів у папках `www/<site>/`.
  - Старт сервера більше не блокується мережевим запитом новин — оновлення виконується у фоні.
- **Оновлений Online-інсталятор (`UAServer-Online.exe`):**
  - Замість прихованого вікна показує живий прогрес-бар (завантажені МБ та відсотки).
  - Використовує потокове завантаження `.NET HttpClient` і швидке розпакування `ZipFile::ExtractToDirectory`.

## Збірка

Workflow: [Build UAServer packages](https://github.com/portallcomua/uaserver/actions/workflows/release.yml)
