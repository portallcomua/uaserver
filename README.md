# UAServer Free 8.5.10

Максимально оптимізований портативний локальний вебсервер для Windows (WordPress, Joomla, OpenCart, PHP): Nginx, MariaDB, PHP 8.5 / 7.4 та phpMyAdmin.
Працює стабільно й швидко як на ПК (HDD/SSD), так і на USB-флешці — незалежно від літери диска, пробілів чи кирилиці в шляху.

## Завантаження

Завжди використовуйте постійні посилання на найновіший опублікований реліз:

- **Full — повний офлайн-архів:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip
- **Online — онлайн-інсталятор:** https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Online.zip

## Що виправлено й оптимізовано у 8.5.10

- **100% стабільний запуск на USB-флешці:**
  - Переведено WinSock2-перевірку портів і MariaDB на справжній неблокуючий `ioctlsocket(FIONBIO) + select()` (`ConnectTcpNonBlocking`) замість блокуючого `connect()`, який на Windows зависав по 2 с на закритих портах.
  - Збільшено очікування холодного старту Nginx на USB до `12 с` (на ПК `5 с`) із миттєвим виходом при реальному падінні процесу.
  - Прибрано «фантомні» старі помилки з `nginx_error.log`: перед стартом фіксується зміщення логів, і `ReadLogSinceOffset()` показує лише помилки поточного запуску.
  - Додано кешування перевірки `WorkTmpDir`, `IsRemovableDrive()` і пропуск зайвих `GetLongPathNameW` на USB.
- **Миттєвий вихід із програми (меню «Вийти»):**
  - `StopServer()` переведено на **паралельну зупинку**: одночасно запускає `nginx -s stop` (замість повільного graceful `-s quit`), закриває PHP-воркерів і запускає `mysqladmin shutdown` у фоні (тільки якщо MariaDB реально запущена), очікуючи всі PID в одному циклі.
  - Прибрано зайве видалення папки `session` на кожному виході та холостий запуск `StopServer()` при наявності «битих» `.pid`-файлів без живих процесів.
- **Стабільність PHP / Nginx проти помилки `WSARecv() 10054`:**
  - Для PHP 8.5 встановлено `opcache.jit=disable` (усуває випадкові збої `php-cgi.exe` під WordPress-плагінами), увімкнено `opcache.file_cache_consistency_checks=1`, `PHP_FCGI_CHILDREN=0`, `max_fails=2 fail_timeout=3s` в upstream Nginx і перевірку живих воркерів кожну 1 с.

## Збірка

Workflow автоматично збирає `UAServer-Full.zip` і `UAServer-Online.zip` та публікує реліз: [Build UAServer packages](https://github.com/portallcomua/uaserver/actions/workflows/release.yml)
