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

global installGui := Gui("+AlwaysOnTop", "Встановлення UAServer Free")
installGui.SetFont("s10", "Segoe UI")
installGui.AddText("w520", "Вкажіть папку для встановлення UAServer Free:")
global pathEdit := installGui.AddEdit("w410", defaultDir)
global browseBtn := installGui.AddButton("x+8 yp-1 w100", "Огляд...")
browseBtn.OnEvent("Click", BrowseFolder)
installGui.AddText("xm y+14 w520 c666666", "Інсталятор завантажить повний пакет, розпакує його та перевірить компоненти.")
installGui.AddText("xm y+8 w520 c666666", "Для встановлення потрібен інтернет. Існуючі папки та бази даних не перезаписуються.")

global statusText := installGui.AddText("xm y+14 w520 Hidden", "Підготовка...")
global speedText := installGui.AddText("xm y+4 w520 c155b91 Hidden", "")
global progressBar := installGui.AddProgress("xm y+6 w520 h18 Range0-100 Hidden", 0)

global installBtn := installGui.AddButton("xm y+16 w150 h32 Default", "Встановити")
global cancelBtn := installGui.AddButton("x+10 yp w110 h32", "Скасувати")
installBtn.OnEvent("Click", StartInstall)
cancelBtn.OnEvent("Click", CancelInstall)
installGui.OnEvent("Close", CancelInstall)
installGui.Show("AutoSize Center")

global WorkerPID := 0
global ActiveZipPath := ""
global ActivePs1Path := ""
global ActiveStatusPath := ""
global ActiveTargetDir := ""

BrowseFolder(*) {
    global pathEdit
    selected := DirSelect(pathEdit.Value, 1, "Оберіть папку для встановлення UAServer Free")
    if selected != ""
        pathEdit.Value := RTrim(selected, "\/")
}

CancelInstall(*) {
    global WorkerPID
    SetTimer(PollInstallProgress, 0)
    if WorkerPID && ProcessExist(WorkerPID) {
        try ProcessClose(WorkerPID)
    }
    CleanupTempFiles()
    ExitApp()
}

CleanupTempFiles() {
    global ActiveZipPath, ActivePs1Path, ActiveStatusPath
    for f in [ActiveZipPath, ActivePs1Path, ActiveStatusPath] {
        if f != "" && FileExist(f) {
            try FileDelete(f)
        }
    }
}

StartInstall(*) {
    global AppName, FullUrl, pathEdit, installGui
    global statusText, speedText, progressBar, installBtn, browseBtn
    global WorkerPID, ActiveZipPath, ActivePs1Path, ActiveStatusPath, ActiveTargetDir

    target := RTrim(Trim(pathEdit.Value), "\/")
    if target = "" {
        MsgBox("Вкажіть папку для встановлення.", AppName, "Icon!")
        return
    }
    if !RegExMatch(target, "^[A-Za-z]:\\") {
        MsgBox("Виберіть папку на локальному диску або флешці, наприклад D:\UAServer або E:\UAServer.", AppName, "Icon!")
        return
    }

    if DirExist(target) {
        Loop Files target "\*", "FD" {
            MsgBox("Вибрана папка не порожня. Оберіть нову порожню папку, щоб не перезаписати наявні файли, сайти або бази даних.", AppName, "Icon!")
            return
        }
    }

    try {
        if !DirExist(target)
            DirCreate(target)
    } catch as err {
        MsgBox("Не вдалося створити папку:`n" err.Message, AppName, "Iconx")
        return
    }

    ActiveTargetDir := target
    stamp := A_TickCount
    ActiveZipPath := A_Temp "\UAServer-Full-" stamp ".zip"
    ActivePs1Path := A_Temp "\UAServer-Install-" stamp ".ps1"
    ActiveStatusPath := A_Temp "\UAServer-Status-" stamp ".txt"

    pathEdit.Enabled := false
    browseBtn.Enabled := false
    installBtn.Enabled := false
    statusText.Visible := true
    speedText.Visible := true
    speedText.Value := "Швидкість: вимірювання..."
    progressBar.Visible := true
    progressBar.Value := 2
    statusText.Value := "Крок 1/3: Завантаження повного пакета з GitHub..."
    installGui.Show("AutoSize")

    psUrl := StrReplace(FullUrl, "'", "''")
    psZip := StrReplace(ActiveZipPath, "'", "''")
    psTarget := StrReplace(target, "'", "''")
    psStatus := StrReplace(ActiveStatusPath, "'", "''")

    ps := "$ErrorActionPreference = 'Stop'`r`n"
        . "$ProgressPreference = 'SilentlyContinue'`r`n"
        . "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12`r`n"
        . "Add-Type -AssemblyName System.Net.Http`r`n"
        . "Add-Type -AssemblyName System.IO.Compression.FileSystem`r`n"
        . "$statusFile = '" psStatus "'`r`n"
        . "function Set-Status([string]$text) { [System.IO.File]::WriteAllText($statusFile, $text, [System.Text.Encoding]::UTF8) }`r`n"
        . "try {`r`n"
        . "    Set-Status 'DOWNLOAD|0|Підключення до GitHub...|Очікування відповіді сервера...'`r`n"
        . "    $handler = New-Object System.Net.Http.HttpClientHandler`r`n"
        . "    $handler.AllowAutoRedirect = $true`r`n"
        . "    $client = New-Object System.Net.Http.HttpClient($handler)`r`n"
        . "    $client.Timeout = [TimeSpan]::FromMinutes(30)`r`n"
        . "    $client.DefaultRequestHeaders.UserAgent.ParseAdd('UAServer-Online-Installer/8.5.12')`r`n"
        . "    $resp = $client.GetAsync('" psUrl "', [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()`r`n"
        . "    $resp.EnsureSuccessStatusCode()`r`n"
        . "    $total = $resp.Content.Headers.ContentLength`r`n"
        . "    $stream = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()`r`n"
        . "    $fs = [System.IO.File]::Create('" psZip "')`r`n"
        . "    $buf = New-Object byte[] 262144`r`n"
        . "    $readTotal = [int64]0`r`n"
        . "    $lastBytes = [int64]0`r`n"
        . "    $swTotal = [System.Diagnostics.Stopwatch]::StartNew()`r`n"
        . "    $swTick = [System.Diagnostics.Stopwatch]::StartNew()`r`n"
        . "    $emaSpeed = 0.0`r`n"
        . "    while (($read = $stream.Read($buf, 0, $buf.Length)) -gt 0) {`r`n"
        . "        $fs.Write($buf, 0, $read)`r`n"
        . "        $readTotal += $read`r`n"
        . "        $elapsedMs = $swTick.ElapsedMilliseconds`r`n"
        . "        if ($elapsedMs -ge 250 -or ($total -and $readTotal -eq $total)) {`r`n"
        . "            $sec = [math]::Max(0.05, $elapsedMs / 1000.0)`r`n"
        . "            $instSpeed = ($readTotal - $lastBytes) / $sec`r`n"
        . "            if ($emaSpeed -le 0) { $emaSpeed = $instSpeed } else { $emaSpeed = ($emaSpeed * 0.65) + ($instSpeed * 0.35) }`r`n"
        . "            $lastBytes = $readTotal`r`n"
        . "            $swTick.Restart()`r`n"
        . "            $speedStr = if ($emaSpeed -ge 1048576) { ([math]::Round($emaSpeed / 1MB, 2).ToString('0.00') + ' МБ/с') } else { ([math]::Round($emaSpeed / 1KB, 0).ToString() + ' КБ/с') }`r`n"
        . "            $mb = [math]::Round($readTotal / 1MB, 1)`r`n"
        . "            if ($total -gt 0) {`r`n"
        . "                $totMb = [math]::Round($total / 1MB, 1)`r`n"
        . "                $pctRaw = [math]::Round(($readTotal * 100.0) / $total, 0)`r`n"
        . "                $pct = [math]::Min(75, [int](($readTotal * 75) / $total))`r`n"
        . "                $eta = ''`r`n"
        . "                if ($emaSpeed -gt 1024) {`r`n"
        . "                    $remSec = [int][math]::Ceiling(($total - $readTotal) / $emaSpeed)`r`n"
        . "                    $eta = if ($remSec -ge 60) { (' · залишилось ~' + [math]::Floor($remSec / 60) + ' хв ' + ($remSec % 60) + ' с') } else { (' · залишилось ~' + $remSec + ' с') }`r`n"
        . "                }`r`n"
        . "                Set-Status ('DOWNLOAD|' + $pct + '|Крок 1/3: Завантажено ' + $mb + ' / ' + $totMb + ' МБ (' + $pctRaw + '%)|Швидкість: ' + $speedStr + $eta)`r`n"
        . "            } else {`r`n"
        . "                Set-Status ('DOWNLOAD|35|Крок 1/3: Завантажено ' + $mb + ' МБ|Швидкість: ' + $speedStr)`r`n"
        . "            }`r`n"
        . "        }`r`n"
        . "    }`r`n"
        . "    $avgSpeed = if ($swTotal.Elapsed.TotalSeconds -gt 0) { [math]::Round(($readTotal / 1MB) / $swTotal.Elapsed.TotalSeconds, 2) } else { 0 }`r`n"
        . "    $fs.Close(); $stream.Close(); $resp.Dispose(); $client.Dispose()`r`n"
        . "    if (!(Test-Path -LiteralPath '" psZip "') -or (Get-Item -LiteralPath '" psZip "').Length -lt 1000000) { throw 'Архів не завантажився повністю.' }`r`n"
        . "    Set-Status ('EXTRACT|80|Крок 2/3: Розпакування файлів...|Середня швидкість завантаження: ' + $avgSpeed + ' МБ/с')`r`n"
        . "    [System.IO.Compression.ZipFile]::ExtractToDirectory('" psZip "', '" psTarget "')`r`n"
        . "    Set-Status 'VERIFY|95|Крок 3/3: Перевірка PHP, MariaDB, Nginx та phpMyAdmin...|Перевірка цілісності компонентів...'`r`n"
        . "    $required = @('UAServer.exe','logo.ico','bin\mysql\bin\mysqld.exe','bin\nginx\nginx.exe','bin\php85\php-cgi.exe','bin\php74\php-cgi.exe','bin\phpmyadmin\index.php','start\index.html','app\cacert.pem')`r`n"
        . "    foreach ($f in $required) { if (!(Test-Path -LiteralPath (Join-Path '" psTarget "' $f))) { throw ('Не знайдено файл: ' + $f) } }`r`n"
        . "    Set-Status ('DONE|100|Встановлення завершено!|Середня швидкість: ' + $avgSpeed + ' МБ/с')`r`n"
        . "} catch {`r`n"
        . "    if ($fs) { try { $fs.Close() } catch {} }`r`n"
        . "    if ($stream) { try { $stream.Close() } catch {} }`r`n"
        . "    if ($resp) { try { $resp.Dispose() } catch {} }`r`n"
        . "    if ($client) { try { $client.Dispose() } catch {} }`r`n"
        . "    Set-Status ('ERROR|0|' + $_.Exception.Message + '|Помилка')`r`n"
        . "    exit 1`r`n"
        . "}`r`n"

    FileAppend(ps, ActivePs1Path, "UTF-8")

    WorkerPID := 0
    Run('powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "' ActivePs1Path '"', , "Hide", &WorkerPID)
    SetTimer(PollInstallProgress, 200)
}

PollInstallProgress(*) {
    global WorkerPID, ActiveStatusPath, ActiveTargetDir, AppName
    global statusText, speedText, progressBar, pathEdit, browseBtn, installBtn, installGui

    if FileExist(ActiveStatusPath) {
        try {
            line := Trim(FileRead(ActiveStatusPath, "UTF-8"))
            parts := StrSplit(line, "|", , 4)
            if parts.Length >= 3 {
                state := parts[1]
                pct := IsInteger(parts[2]) ? Integer(parts[2]) : 0
                msg := parts[3]
                spd := parts.Length >= 4 ? parts[4] : ""

                progressBar.Value := pct
                statusText.Value := msg
                if spd != ""
                    speedText.Value := spd

                if state = "DONE" {
                    SetTimer(PollInstallProgress, 0)
                    FinishInstallSuccess()
                    return
                } else if state = "ERROR" {
                    SetTimer(PollInstallProgress, 0)
                    FinishInstallError(msg)
                    return
                }
            }
        } catch {
        }
    }

    if WorkerPID && !ProcessExist(WorkerPID) {
        SetTimer(PollInstallProgress, 0)
        FinishInstallError("Процес встановлення несподівано завершився. Перевірте інтернет та права доступу до папки.")
    }
}

FinishInstallSuccess() {
    global ActiveTargetDir, AppName, installGui

    iconPath := ActiveTargetDir "\logo.ico"
    if !FileExist(iconPath)
        iconPath := ActiveTargetDir "\UAServer.exe"
    try FileCreateShortcut(ActiveTargetDir "\UAServer.exe", A_Desktop "\UAServer.lnk", ActiveTargetDir, "", "Запуск UAServer Free", iconPath)

    CleanupTempFiles()
    installGui.Hide()

    answer := MsgBox(
        "UAServer Free успішно встановлено!" Chr(10) Chr(10) "Папка: " ActiveTargetDir Chr(10) Chr(10) "Запустити сервер зараз?",
        AppName,
        "YesNo Iconi"
    )
    if answer = "Yes"
        Run('"' ActiveTargetDir '\UAServer.exe"', ActiveTargetDir)
    ExitApp()
}

FinishInstallError(reason) {
    global AppName, pathEdit, browseBtn, installBtn, statusText, speedText, progressBar

    CleanupTempFiles()
    pathEdit.Enabled := true
    browseBtn.Enabled := true
    installBtn.Enabled := true
    progressBar.Value := 0
    statusText.Value := "Помилка встановлення."
    speedText.Value := ""

    MsgBox(
        "Встановлення не завершилося." Chr(10) Chr(10) "Причина: " reason Chr(10) Chr(10) "Перевірте інтернет-з'єднання та повторіть спробу в порожню папку.",
        AppName,
        "Iconx"
    )
}
