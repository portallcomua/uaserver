# UAServer Free 8.5.7

Портативний локальний вебсервер для Windows: Nginx, MariaDB, PHP 8.5 / 7.4 та phpMyAdmin.
Повністю готовий до перенесення між ПК та запуску безпосередньо з USB-флешки — незалежно від літери диска, пробілів чи кирилиці в шляху.

## Завантаження

Завжди використовуйте постійні посилання на найновіший опублікований реліз:

- **Full — повний офлайн-архів:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip
- **Online — онлайн-інсталятор:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Online.zip

## Що нового у 8.5.7

- **Виправлено збій «Помилка запуску: Failed» після відкриття стартової сторінки:**
  - `WriteTextFile()` переведено з `FileDelete` + `FileAppend` на атомарний перезапис `FileOpen(..., "w")` із пропуском незмінених файлів, скиданням атрибуту Read-Only та повторними спробами при блокуванні антивірусом або Nginx `sendfile`.
  - Некритичні кроки після запуску (`BuildStartPage`, `UpdateMenu`, `TrayTip`, відкриття браузера) ізольовано від аварійного `StopServer()`, а стартова сторінка відкривається після готовності всіх трьох сервісів і фінального запису `index.html`.
  - Виправлено порядок аргументів `TrayTip(Text, Title, Options)` в AutoHotkey v2 та додано детальну діагностику помилок (`What`, `Line`, `Extra`) у `logs/uaserver_startup.log`.
- **Максимальна швидкість (рівень OpenServer і швидше):**
  - Повернуто повний шлях `--defaults-file` та прямий запуск `nginx -t` (без ламання лапок), увімкнено `listen [::]:80` поряд із IPv4, `skip-name-resolve`, `innodb_doublewrite=0`, PHP 8.5 JIT і кешування конфігів `ConfigSig`.
- **Лічильник швидкості завантаження, автооновлення з GitHub і синхронізація (`Флешка ↔ ПК`):**
  - `UAServer-Online.exe` та вбудований автооновитель (меню трею доступне як **ЛКМ**, так і **ПКМ**) показують реальну швидкість завантаження (`МБ/с`), відсотки та ETA, а синхронізатор копіює лише нові й змінені файли `www` та `bin\mysql\data`.

## Збірка

Workflow автоматично збирає `UAServer-Full.zip` і `UAServer-Online.zip` та публікує реліз: [Build UAServer packages](https://github.com/portallcomua/uaserver/actions/workflows/release.yml)
