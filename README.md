# UAServer Free 8.5.6

Портативний локальний вебсервер для Windows: Nginx, MariaDB, PHP 8.5 / 7.4 та phpMyAdmin.
Повністю готовий до перенесення між ПК та запуску безпосередньо з USB-флешки — незалежно від літери диска, пробілів чи кирилиці в шляху.

## Завантаження

Завжди використовуйте постійні посилання на найновіший опублікований реліз:

- **Full — повний офлайн-архів:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip
- **Online — онлайн-інсталятор:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Online.zip

## Що нового у 8.5.6

- **Виправлено регресії запуску (на базі робочого `UAServer2.ahk`):**
  - `mysqld.exe` тепер завжди запускається з повним шляхом `--defaults-file="..."` (без відносного `my.ini`), а `nginx.exe -t` виконується напряму без обгортки `cmd.exe /c`, яка ламала лапки.
  - Прибрано `SO_EXCLUSIVEADDRUSE` із перевірки портів, щоб сервер не перестрибував на `8080`/`3307` під час перезапуску через `TIME_WAIT`.
  - Збережено коректну обробку завершення Windows (`OnExit`, `WM_QUERYENDSESSION`, `WM_ENDSESSION`), ініціалізацію MariaDB `data\` на поточному диску, підтримку PHP 7.4/8.5 та `cacert.pem`.
- **Максимальна швидкість (рівень OpenServer і швидше):**
  - Додано `listen [::]:80` поряд із IPv4 `listen 80` (усуває 1–2-секундне очікування `::1` на `localhost` у Windows).
  - Увімкнено `skip-name-resolve`, `innodb_doublewrite=0`, `performance_schema=OFF` у MariaDB 12, `opcache.jit=tracing` у PHP 8.5 та `open_file_cache` / `access_log off` у Nginx.
  - Додано кешування конфігурацій (`ConfigSig` у `settings.ini`): при повторному старті в тій самій папці конфіги й `nginx -t` пропускаються, процеси запускаються паралельно, а стартова сторінка відкривається миттєво з індикатором часу відповіді (`мс`).
  - Тригер синхронізації перенесено в `%TEMP%`, щоб не турбувати USB-флешку фоновим опитуванням.
- **Лічильник швидкості завантаження та реальне автооновлення з GitHub:**
  - `UAServer-Online.exe` показує реальну швидкість завантаження (`МБ/с` або `КБ/с`), відсотки та орієнтовний час до завершення.
  - У меню трею (відкривається як **ЛКМ**, так і **ПКМ**) додано автооновлення з GitHub (`v8.5.6.<build>`), яке завантажує свіжу версію зі збереженням ваших `www\`, `bin\mysql\data\`, `settings.ini` та `php.ini`.
- **Синхронізація між локальними серверами (`Флешка ↔ ПК`):**
  - Аналізує і копіює тільки нові та змінені файли сайтів (`www`) та баз даних (`bin\mysql\data`) з безпечною зупинкою MariaDB.

## Збірка

Workflow автоматично збирає `UAServer-Full.zip` і `UAServer-Online.zip` та публікує реліз: [Build UAServer packages](https://github.com/portallcomua/uaserver/actions/workflows/release.yml)
