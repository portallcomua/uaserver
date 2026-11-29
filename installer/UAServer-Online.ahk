#Requires AutoHotkey v2.0
#SingleInstance Force

AppName := "UAServer Free"
FullUrl := "https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip"

; На ПК з диском D використовуємо звичний шлях.
; Якщо диска D немає — пропонуємо папку Документи.
if DriveExist("D:")
    DefaultDir := "D:\\UAServer"
else
    DefaultDir := A_MyDocuments "\\UAServer"

if !DirExist(DefaultDir) {
    try DirCreate(DefaultDir)
}

targetDir := DirSelect(DefaultDir, 1, "Оберіть папку для встановлення UAServer Free")
if targetDir = ""
    ExitApp

if FileExist(targetDir "\\UAServer.exe") || DirExist(targetDir "\\bin") {
    MsgBox(
        "Обрана папка вже містить UAServer або папку bin."
        . "`nОберіть порожню папку, щоб не перезаписати сайти та бази даних.",
        AppName,
        "Icon!"
    )
    ExitApp
}

zipPath := A_Temp "\\UAServer-Full-" A_TickCount ".zip"
TrayTip("UAServer Free", "Завантаження повного пакета з GitHub. Зачекайте...", 1)

try {
    Download(FullUrl, zipPath)
} catch as err {
    TrayTip()
    MsgBox(
        "Не вдалося завантажити UAServer-Full.zip."
        . "`nПеревірте інтернет-з'єднання."
        . "`n`nДеталі: " err.Message,
        AppName,
        "Iconx"
    )
    ExitApp
}
TrayTip()

if !FileExist(zipPath) || FileGetSize(zipPath) < 1000000 {
    try FileDelete(zipPath)
    MsgBox("Завантажений архів відсутній або неповний. Спробуйте ще раз.", AppName, "Iconx")
    ExitApp
}

; PowerShell отримує коректно екрановані шляхи навіть якщо
; у назві папки є пробіли або апостроф.
psZip := StrReplace(zipPath, "'", "''")
psTarget := StrReplace(targetDir, "'", "''")
psScript := " $ErrorActionPreference = 'Stop'; "
    . "Expand-Archive -LiteralPath '" psZip "' -DestinationPath '" psTarget "' -Force; "
    . "if (!(Test-Path -LiteralPath '" psTarget "\\UAServer.exe')) { throw 'UAServer.exe is missing'; }; "
    . "if (!(Test-Path -LiteralPath '" psTarget "\\bin\\mysql\\bin\\mysqld.exe')) { throw 'MariaDB is missing'; }; "
    . "if (!(Test-Path -LiteralPath '" psTarget "\\bin\\nginx\\nginx.exe')) { throw 'Nginx is missing'; }; "
    . "if (!(Test-Path -LiteralPath '" psTarget "\\bin\\php85\\php-cgi.exe')) { throw 'PHP 8.5 is missing'; }; "
    . "if (!(Test-Path -LiteralPath '" psTarget "\\bin\\phpmyadmin\\index.php')) { throw 'phpMyAdmin is missing'; }"

q := Chr(34)
psCommand := "powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "
    . q psScript q

TrayTip("UAServer Free", "Розпакування та перевірка компонентів...", 1)

try {
    exitCode := RunWait(psCommand, , "Hide")
} catch as err {
    exitCode := -1
    installError := err.Message
}

TrayTip()
try FileDelete(zipPath)

if exitCode != 0 {
    detail := IsSet(installError) ? installError : "PowerShell повернув код " exitCode
    MsgBox(
        "Встановлення не завершилося."
        . "`n" detail
        . "`n`nФайли, які вже розпаковано, залишено для перевірки.",
        AppName,
        "Iconx"
    )
    ExitApp
}

iconPath := targetDir "\logo.ico"
if !FileExist(iconPath)
    iconPath := targetDir "\UAServer.exe"

try {
    FileCreateShortcut(
        targetDir "\UAServer.exe",
        A_Desktop "\UAServer.lnk",
        targetDir,
        "",
        "Запуск UAServer Free",
        iconPath
    )
} catch as err {
    MsgBox("Сервер встановлено, але ярлик створити не вдалося: " err.Message, AppName, "Icon!")
}

MsgBox(
    "UAServer Free успішно встановлено!"
    . "`nПапка: " targetDir
    . "`n`nНатисніть OK, щоб запустити сервер.",
    AppName,
    "Iconi"
)

Run('"' targetDir "\\UAServer.exe" '"', targetDir)
ExitApp
