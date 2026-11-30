#Requires AutoHotkey v2.0
#SingleInstance Force

AppName := "UAServer Free"
FullUrl := "https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip"

defaultDir := InStr(DriveGetList(), "D") ? "D:\UAServer" : A_MyDocuments "\UAServer"
if DirExist(defaultDir) && (FileExist(defaultDir "\UAServer.exe") || DirExist(defaultDir "\bin"))
    defaultDir := A_MyDocuments "\UAServer"

installGui := Gui("+AlwaysOnTop", "Встановлення UAServer Free")
installGui.SetFont("s10", "Segoe UI")
installGui.AddText("w490", "Виберіть папку, у яку буде встановлено UAServer Free:")
pathEdit := installGui.AddEdit("w390", defaultDir)
browseBtn := installGui.AddButton("x+8 yp-1 w90", "Огляд...")
browseBtn.OnEvent("Click", BrowseFolder)
installGui.AddText("xm y+14 w490 c666666", "Інсталятор завантажить повний пакет, розпакує його та перевірить усі компоненти.")
statusText := installGui.AddText("xm y+16 w490", "Готово до встановлення.")
progress := installGui.AddProgress("xm y+8 w490 h18 Range0-100", 0)
installBtn := installGui.AddButton("xm y+18 w150 h32 Default", "Встановити")
cancelBtn := installGui.AddButton("x+10 yp w110 h32", "Скасувати")
installBtn.OnEvent("Click", BeginInstall)
cancelBtn.OnEvent("Click", (*) => ExitApp())
installGui.OnEvent("Close", (*) => ExitApp())
installGui.Show("AutoSize Center")

workerStatus := A_Temp "\UAServer-Online-" A_TickCount ".status"
workerScript := A_Temp "\UAServer-Online-" A_TickCount ".ps1"
workerPid := 0
installTarget := ""
SetTimer(CheckWorker, 500)

BrowseFolder(*) {
    global pathEdit
    selected := DirSelect(pathEdit.Value, 1, "Оберіть папку для встановлення UAServer Free")
    if selected != ""
        pathEdit.Value := selected
}

BeginInstall(*) {
    global AppName, pathEdit, statusText, progress, installBtn, cancelBtn
    global FullUrl, workerStatus, workerScript, workerPid, installTarget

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
        if (FileExist(target "\UAServer.exe") || DirExist(target "\bin") || DirExist(target "\app")) {
            MsgBox("У вибраній папці вже є UAServer або інша програма." Chr(10) Chr(10) "Виберіть нову порожню папку, щоб не перезаписати сайти та бази даних.", AppName, "Icon!")
            return
        }
        try {
            if DirGetSize(target, "R") > 0 {
                MsgBox("Вибрана папка не порожня. Виберіть порожню папку, щоб нічого не перезаписати.", AppName, "Icon!")
                return
            }
        } catch {
            MsgBox("Не вдалося перевірити вибрану папку. Виберіть іншу порожню папку.", AppName, "Icon!")
            return
        }
    }

    installTarget := target
    try DirCreate(target)

    installBtn.Enabled := false
    cancelBtn.Enabled := false
    pathEdit.Enabled := false
    statusText.Text := "Підготовка інсталятора..."
    progress.Value := 5

    zipPath := A_Temp "\UAServer-Full-" A_TickCount ".zip"
    psZip := StrReplace(zipPath, "'", "''")
    psTarget := StrReplace(target, "'", "''")
    psStatus := StrReplace(workerStatus, "'", "''")
    psUrl := StrReplace(FullUrl, "'", "''")
    nl := Chr(13) Chr(10)

    ps := "$ErrorActionPreference = 'Stop'" nl
        . "$ProgressPreference = 'SilentlyContinue'" nl
        . "$zip = '" psZip "'" nl
        . "$target = '" psTarget "'" nl
        . "$status = '" psStatus "'" nl
        . "try {" nl
        . "  Set-Content -LiteralPath $status -Value 'DOWNLOAD' -Encoding UTF8" nl
        . "  Invoke-WebRequest -UseBasicParsing -Uri '" psUrl "' -OutFile $zip" nl
        . "  if (!(Test-Path -LiteralPath $zip) -or (Get-Item -LiteralPath $zip).Length -lt 1000000) { throw 'Архів завантажено не повністю.' }" nl
        . "  Set-Content -LiteralPath $status -Value 'EXTRACT' -Encoding UTF8" nl
        . "  Expand-Archive -LiteralPath $zip -DestinationPath $target -Force" nl
        . "  Set-Content -LiteralPath $status -Value 'VERIFY' -Encoding UTF8" nl
        . "  $required = @('UAServer.exe','logo.ico','bin\mysql\bin\mysqld.exe','bin\nginx\nginx.exe','bin\php85\php-cgi.exe','bin\php74\php-cgi.exe','bin\phpmyadmin\index.php','start\index.html')" nl
        . "  foreach ($item in $required) { if (!(Test-Path -LiteralPath (Join-Path $target $item))) { throw ('Не знайдено обов’язковий файл: ' + $item) } }" nl
        . "  Remove-Item -LiteralPath $zip -Force" nl
        . "  Set-Content -LiteralPath $status -Value 'DONE' -Encoding UTF8" nl
        . "} catch {" nl
        . "  Set-Content -LiteralPath $status -Value ('ERROR|' + $_.Exception.Message) -Encoding UTF8" nl
        . "  exit 1" nl
        . "}" nl

    try {
        if FileExist(workerStatus)
            FileDelete(workerStatus)
        if FileExist(workerScript)
            FileDelete(workerScript)
        FileAppend(ps, workerScript, "UTF-8")
        cmd := 'powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "' workerScript '"'
        Run(cmd, , "Hide", &workerPid)
    } catch as err {
        statusText.Text := "Не вдалося запустити процес встановлення."
        MsgBox("Помилка запуску інсталятора:" Chr(10) err.Message, AppName, "Iconx")
        RestoreControls()
    }
}

CheckWorker() {
    global workerStatus, statusText, progress, installTarget, AppName
    if !FileExist(workerStatus)
        return
    try state := Trim(FileRead(workerStatus))
    catch
        return

    switch {
        case state = "DOWNLOAD":
            statusText.Text := "Завантаження повного пакета з GitHub. Зачекайте..."
            progress.Value := 20
        case state = "EXTRACT":
            statusText.Text := "Розпакування компонентів. Це може тривати кілька хвилин..."
            progress.Value := 55
        case state = "VERIFY":
            statusText.Text := "Перевірка PHP, MariaDB, Nginx та phpMyAdmin..."
            progress.Value := 90
        case state = "DONE":
            SetTimer(CheckWorker, 0)
            progress.Value := 100
            statusText.Text := "Встановлення завершено успішно."
            FinishInstall()
        case SubStr(state, 1, 6) = "ERROR|":
            SetTimer(CheckWorker, 0)
            statusText.Text := "Під час встановлення сталася помилка."
            detail := SubStr(state, 7)
            MsgBox("UAServer не встановлено повністю." Chr(10) Chr(10) "Причина: " detail Chr(10) Chr(10) "Неповні файли залишено в папці встановлення для діагностики. Наявні сайти та бази даних інсталятор не видаляв.", AppName, "Iconx")
            CleanupWorker()
            RestoreControls()
    }
}

FinishInstall() {
    global installTarget, AppName
    iconPath := installTarget "\logo.ico"
    if !FileExist(iconPath)
        iconPath := installTarget "\UAServer.exe"
    try {
        FileCreateShortcut(installTarget "\UAServer.exe", A_Desktop "\UAServer.lnk", installTarget, "", "Запуск UAServer Free", iconPath)
    } catch as err {
        MsgBox("Сервер встановлено, але ярлик створити не вдалося:" Chr(10) err.Message, AppName, "Icon!")
    }
    CleanupWorker()
    answer := MsgBox("UAServer Free успішно встановлено!" Chr(10) Chr(10) "Папка: " installTarget Chr(10) Chr(10) "Запустити сервер зараз?", AppName, "YesNo Iconi")
    if answer = "Yes"
        Run('"' installTarget "\UAServer.exe" '"', installTarget)
    ExitApp()
}

CleanupWorker() {
    global workerStatus, workerScript
    try {
        if FileExist(workerStatus)
            FileDelete(workerStatus)
    }
    try {
        if FileExist(workerScript)
            FileDelete(workerScript)
    }
}

RestoreControls() {
    global installBtn, cancelBtn, pathEdit
    installBtn.Enabled := true
    cancelBtn.Enabled := true
    pathEdit.Enabled := true
}
