#Requires AutoHotkey v2.0
#SingleInstance Force

AppName := "UAServer Free"
FullUrl := "https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip"

if InStr(DriveGetList(), "D")
    defaultDir := "D:\UAServer"
else
    defaultDir := A_MyDocuments "\UAServer"

if DirExist(defaultDir) && (FileExist(defaultDir "\UAServer.exe") || DirExist(defaultDir "\bin"))
    defaultDir := A_MyDocuments "\UAServer-New"

installGui := Gui("+AlwaysOnTop", "Встановлення UAServer Free")
installGui.SetFont("s10", "Segoe UI")
installGui.AddText("w480", "Вкажіть папку для встановлення UAServer Free:")
pathEdit := installGui.AddEdit("w380", defaultDir)
browseBtn := installGui.AddButton("x+8 yp-1 w90", "Огляд...")
browseBtn.OnEvent("Click", BrowseFolder)
installGui.AddText("xm y+14 w480 c666666", "Інсталятор завантажить повний пакет, розпакує його та перевірить компоненти.")
installGui.AddText("xm y+8 w480 c666666", "Для встановлення потрібен інтернет. Існуючі папки та бази даних не перезаписуються.")
installBtn := installGui.AddButton("xm y+18 w150 h32 Default", "Встановити")
cancelBtn := installGui.AddButton("x+10 yp w110 h32", "Скасувати")
installBtn.OnEvent("Click", StartInstall)
cancelBtn.OnEvent("Click", (*) => ExitApp())
installGui.OnEvent("Close", (*) => ExitApp())
installGui.Show("AutoSize Center")

BrowseFolder(*) {
    global pathEdit
    selected := DirSelect(pathEdit.Value, 1, "Оберіть папку для встановлення UAServer Free")
    if selected != ""
        pathEdit.Value := selected
}

StartInstall(*) {
    global AppName, FullUrl, pathEdit, installGui

    target := Trim(pathEdit.Value)
    if target = "" {
        MsgBox("Вкажіть папку для встановлення.", AppName, "Icon!")
        return
    }
    if !RegExMatch(target, "^[A-Za-z]:\\") {
        MsgBox("Виберіть папку на локальному диску, наприклад D:\UAServer.", AppName, "Icon!")
        return
    }

    if DirExist(target) {
        Loop Files target "\*", "FD" {
            MsgBox("Вибрана папка не порожня. Оберіть нову порожню папку, щоб не перезаписати наявні файли, сайти або бази даних.", AppName, "Icon!")
            return
        }
    }

    try DirCreate(target)
    installGui.Hide()

    zipPath := A_Temp "\UAServer-Full-" A_TickCount ".zip"
    ps1Path := A_Temp "\UAServer-Install-" A_TickCount ".ps1"

    try {
        TrayTip("UAServer Free", "Крок 1 із 3: завантаження повного пакета. Зачекайте...", 1)
        Download(FullUrl, zipPath)

        if !FileExist(zipPath) || FileGetSize(zipPath) < 1000000
            throw Error("Архів не завантажився повністю. Перевірте інтернет і повторіть спробу.")

        TrayTip("UAServer Free", "Крок 2 із 3: розпакування файлів. Це може тривати кілька хвилин...", 1)

        psZip := StrReplace(zipPath, "'", "''")
        psTarget := StrReplace(target, "'", "''")
        ps := "$ErrorActionPreference='Stop'; "
            . "Expand-Archive -LiteralPath '" psZip "' -DestinationPath '" psTarget "' -Force; "
            . "$required=@('UAServer.exe','logo.ico','bin\mysql\bin\mysqld.exe','bin\nginx\nginx.exe','bin\php85\php-cgi.exe','bin\php74\php-cgi.exe','bin\phpmyadmin\index.php','start\index.html'); "
            . "foreach($f in $required){if(!(Test-Path -LiteralPath (Join-Path '" psTarget "' $f))){throw ('Не знайдено файл: '+$f)}}"
        FileAppend(ps, ps1Path, "UTF-8")

        TrayTip("UAServer Free", "Крок 3 із 3: перевірка PHP, MariaDB, Nginx та phpMyAdmin...", 1)
        exitCode := RunWait('powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "' ps1Path '"', , "Hide")
        if exitCode != 0
            throw Error("Не вдалося розпакувати або перевірити всі компоненти. Код помилки: " exitCode)

        iconPath := target "\logo.ico"
        if !FileExist(iconPath)
            iconPath := target "\UAServer.exe"
        try FileCreateShortcut(target "\UAServer.exe", A_Desktop "\UAServer.lnk", target, "", "Запуск UAServer Free", iconPath)

        TrayTip()
        try FileDelete(zipPath)
        try FileDelete(ps1Path)

        answer := MsgBox("UAServer Free успішно встановлено!" Chr(10) Chr(10) "Папка: " target Chr(10) Chr(10) "Запустити сервер зараз?", AppName, "YesNo Iconi")
        if answer = "Yes"
            Run('"' target "\UAServer.exe" '"', target)
        ExitApp()
    } catch as err {
        TrayTip()
        try FileDelete(zipPath)
        try FileDelete(ps1Path)
        MsgBox("Встановлення не завершилося." Chr(10) Chr(10) "Причина: " err.Message Chr(10) Chr(10) "Неповні файли залишено в папці встановлення. Ваші інші папки інсталятор не видаляв.", AppName, "Iconx")
        installGui.Show()
    }
}
