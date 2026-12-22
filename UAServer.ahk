#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent()

; ============================================================
; UAServer Free 8.5.12 (Turbo & USB Rock-Solid Edition)
; Портативний локальний сервер (Nginx + PHP FastCGI Pool + MariaDB + phpMyAdmin)
; - Миттєвий запуск і вихід без WMI, зайвих мережевих запитів і зависань на USB
; - Меню в треї відкривається лівим кліком (ЛКМ) і правим кліком (ПКМ)
; - Розумна синхронізація між локальними серверами (Флешка <-> ПК)
; - Автоматичне оновлення з GitHub зі збереженням www та bin\mysql\data
; ============================================================

global AppName := "UAServer Free"
global AppVersion := "8.5.12"
global AppBuildTag := "v8.5.12.0"
global BaseDir := RTrim(A_ScriptDir, "\/")

global DefaultHttpPort := 80
global DefaultPhpPort := 9000
global DefaultMysqlPort := 3306
global PhpWorkerCount := 3
global CachedWorkTmpKey := ""
global CachedWorkTmpDir := ""
global IsRemovableCached := -1
global WorkerJobHandle := 0

global CurPort := DefaultHttpPort
global PhpPort := DefaultPhpPort
global MysqlPort := DefaultMysqlPort
global CurPHP := "8.5"
global Language := "uk"

global AvailableLanguages := [
    {code: "uk", name: "Українська"},
    {code: "en", name: "English"}
]

global NginxDir := BaseDir "\bin\nginx"
global PhpDir := BaseDir "\bin\php85"
global MysqlDir := BaseDir "\bin\mysql"
global PhpMyAdminDir := BaseDir "\bin\phpmyadmin"

global WwwDir := BaseDir "\www"
global TmpDir := BaseDir "\tmp"
global WorkTmpDir := BaseDir "\tmp"
global LogsDir := BaseDir "\logs"
global HomeDir := BaseDir "\www\_uaserver-home"
global CaCertFile := BaseDir "\app\cacert.pem"

global StartDir := BaseDir "\start"
global StartPage := StartDir "\index.html"

global NginxExe := NginxDir "\nginx.exe"
global PhpExe := PhpDir "\php-cgi.exe"
global MysqlExe := MysqlDir "\bin\mysqld.exe"
global MysqlAdminExe := MysqlDir "\bin\mysqladmin.exe"
global MysqlClientExe := MysqlDir "\bin\mysql.exe"

global NginxConf := NginxDir "\conf\nginx.conf"
global PhpIni := PhpDir "\php.ini"
global MysqlIni := MysqlDir "\my.ini"
global MysqlPidFile := LogsDir "\mysqld.pid"
global SyncTriggerFile := A_Temp "\uaserver_sync_" RegExReplace(BaseDir, "[^A-Za-z0-9]", "_") ".trigger"

global NginxPID := 0
global PhpWorkers := []
global MysqlPID := 0
global ServerStarted := false
global IsStopping := false
global IsExiting := false
global LanguageGuiRef := 0
global SyncGuiRef := 0
global SyncQueue := []
global SyncIsRunning := false
global UpdateGuiRef := 0
global UpdateIsRunning := false
global UpdateWorkerPID := 0
global UpdateTimerFn := 0
global UpdateStatusPath := ""
global UpdatePs1Path := ""
global UpdateZipPath := ""

; ============================================================
; ПЕРЕКЛАД І ПОЧАТКОВА МОВА (ДО ПЕРЕВІРКИ МЮТЕКСУ)
; ============================================================

L(uk, en) {
    global Language
    return Language = "uk" ? uk : en
}

DetectInitialLanguage() {
    global Language, BaseDir, AvailableLanguages, AppBuildTag

    versionFile := BaseDir "\app\version.txt"
    if FileExist(versionFile) {
        try {
            verTxt := Trim(FileRead(versionFile, "UTF-8"))
            if verTxt != ""
                AppBuildTag := verTxt
        } catch {
        }
    }

    settingsFile := BaseDir "\settings.ini"
    savedLanguage := ""

    if FileExist(settingsFile) {
        try savedLanguage := IniRead(settingsFile, "General", "Language", "")
    }

    for lang in AvailableLanguages {
        if savedLanguage = lang.code {
            Language := savedLanguage
            return
        }
    }

    systemLanguage := SubStr(A_Language, 3, 2)
    Language := systemLanguage = "22" ? "uk" : "en"
}

DetectInitialLanguage()

global UAServerInstanceMutex := DllCall(
    "CreateMutexW",
    "ptr", 0,
    "int", 1,
    "str", "Local\UAServerFree_MainInstance",
    "ptr"
)
if DllCall("GetLastError", "uint") = 183 {
    MsgBox(
        L(
            "UAServer Free вже запущений. Натисніть ЛКМ або ПКМ по значку біля годинника Windows.",
            "UAServer Free is already running. Click its icon in the Windows system tray."
        ),
        "UAServer Free",
        "Iconi"
    )
    ExitApp()
}

; Меню трею відкривається як лівим (ЛКМ), так і правим (ПКМ) кліком
OnMessage(0x0404, TrayIconNotify)
OnMessage(0x0011, OnQueryEndSession)
OnMessage(0x0016, OnEndSession)
OnExit(OnAppExit)

TrayIconNotify(wParam, lParam, msg, hwnd) {
    if lParam = 0x0202 { ; WM_LBUTTONUP (ЛКМ)
        A_TrayMenu.Show()
        return 1
    }
}

; ============================================================
; ДОПОМІЖНІ ФУНКЦІЇ ШЛЯХІВ (ПОВНА ПОРТАТИВНІСТЬ)
; ============================================================

NginxPath(path) {
    return StrReplace(path, "\", "/")
}

HasNonAscii(value) {
    return RegExMatch(value, "[^\x00-\x7F]") > 0
}

GetShortPath(path) {
    len := DllCall("GetShortPathNameW", "str", path, "ptr", 0, "uint", 0, "uint")
    if !len
        return path
    buf := Buffer(len * 2, 0)
    res := DllCall("GetShortPathNameW", "str", path, "ptr", buf, "uint", len, "uint")
    return res ? StrGet(buf, "UTF-16") : path
}

GetLongPath(path) {
    len := DllCall("GetLongPathNameW", "str", path, "ptr", 0, "uint", 0, "uint")
    if !len
        return path
    buf := Buffer(len * 2, 0)
    res := DllCall("GetLongPathNameW", "str", path, "ptr", buf, "uint", len, "uint")
    return res ? StrGet(buf, "UTF-16") : path
}

NormalizeComparePath(path) {
    cleaned := RTrim(StrReplace(path, "/", "\"), "\")
    if cleaned = ""
        return ""
    if InStr(cleaned, "~") && (FileExist(cleaned) || DirExist(cleaned))
        cleaned := GetLongPath(cleaned)
    return StrLower(cleaned)
}

PortableIniPath(path) {
    if HasNonAscii(path) {
        shortPath := GetShortPath(path)
        if !HasNonAscii(shortPath)
            return NginxPath(shortPath)
    }
    return NginxPath(path)
}

PortableWinPath(path) {
    if HasNonAscii(path) {
        shortPath := GetShortPath(path)
        if !HasNonAscii(shortPath)
            return StrReplace(shortPath, "/", "\")
    }
    return StrReplace(path, "/", "\")
}

WriteTextFile(path, content) {
    SplitPath(path, , &parentDir)

    if parentDir != "" && !DirExist(parentDir)
        DirCreate(parentDir)

    if FileExist(path) {
        try {
            existing := FileRead(path, "UTF-8-RAW")
            if existing == content
                return
        } catch {
        }
        try FileSetAttrib("-R", path)
    }

    lastErr := ""
    loop 6 {
        try {
            f := FileOpen(path, "w", "UTF-8-RAW")
            f.Write(content)
            f.Close()
            return
        } catch as err {
            lastErr := err
            Sleep(30)
        }
    }

    if IsObject(lastErr)
        throw Error(lastErr.Message . " (" path ")", lastErr.What, lastErr.Extra)
    throw Error("Unable to write file: " path)
}

SafeIniWrite(value, filePath, section, key) {
    try {
        if FileExist(filePath)
            try FileSetAttrib("-R", filePath)
        IniWrite(value, filePath, section, key)
        return true
    } catch {
        return false
    }
}

FormatStartupError(err) {
    if !IsObject(err)
        return String(err)
    msg := err.Message
    what := err.HasProp("What") ? Trim(err.What) : ""
    extra := err.HasProp("Extra") ? Trim(String(err.Extra)) : ""
    lineNum := err.HasProp("Line") ? err.Line : 0
    if what != "" || lineNum {
        loc := what != "" ? what : "Line"
        if lineNum
            loc .= ":" lineNum
        msg .= "`n[" loc "]"
    }
    if extra != ""
        msg .= " (" extra ")"
    return msg
}

; ============================================================
; МЕРЕЖЕВІ ПОРТИ (WINSOCK2, < 1 МС)
; ============================================================

IsIpv6Available() {
    wsaData := Buffer(512, 0)
    if DllCall("ws2_32\WSAStartup", "ushort", 0x0202, "ptr", wsaData, "int") != 0
        return false

    ok := false
    try {
        sock6 := DllCall("ws2_32\socket", "int", 23, "int", 1, "int", 6, "ptr")
        if sock6 != -1 {
            addr6 := Buffer(28, 0)
            NumPut("ushort", 23, addr6, 0)
            if DllCall("ws2_32\bind", "ptr", sock6, "ptr", addr6, "int", 28, "int") = 0
                ok := true
            DllCall("ws2_32\closesocket", "ptr", sock6)
        }
    } finally {
        DllCall("ws2_32\WSACleanup")
    }
    return ok
}

IsTcpPortFree(port) {
    wsaData := Buffer(512, 0)
    if DllCall("ws2_32\WSAStartup", "ushort", 0x0202, "ptr", wsaData, "int") != 0
        return true

    isFree := true

    try {
        sock4 := DllCall("ws2_32\socket", "int", 2, "int", 1, "int", 6, "ptr")
        if sock4 != -1 {
            addr4 := Buffer(16, 0)
            NumPut("ushort", 2, addr4, 0)
            portNet := ((port & 0xFF) << 8) | ((port >> 8) & 0xFF)
            NumPut("ushort", portNet, addr4, 2)
            NumPut("uint", 0, addr4, 4)

            if DllCall("ws2_32\bind", "ptr", sock4, "ptr", addr4, "int", 16, "int") != 0
                isFree := false

            DllCall("ws2_32\closesocket", "ptr", sock4)
        }

        if isFree {
            sock6 := DllCall("ws2_32\socket", "int", 23, "int", 1, "int", 6, "ptr")
            if sock6 != -1 {
                addr6 := Buffer(28, 0)
                NumPut("ushort", 23, addr6, 0)
                portNet := ((port & 0xFF) << 8) | ((port >> 8) & 0xFF)
                NumPut("ushort", portNet, addr6, 2)

                if DllCall("ws2_32\bind", "ptr", sock6, "ptr", addr6, "int", 28, "int") != 0
                    isFree := false

                DllCall("ws2_32\closesocket", "ptr", sock6)
            }
        }
    } finally {
        DllCall("ws2_32\WSACleanup")
    }

    return isFree
}

ConnectTcpNonBlocking(port, timeoutMs := 120) {
    sock := DllCall("ws2_32\socket", "int", 2, "int", 1, "int", 6, "ptr")
    if sock = -1
        return -1

    mode := Buffer(4, 0)
    NumPut("uint", 1, mode, 0)
    DllCall("ws2_32\ioctlsocket", "ptr", sock, "uint", 0x8004667E, "ptr", mode, "int")

    addr4 := Buffer(16, 0)
    NumPut("ushort", 2, addr4, 0)
    portNet := ((port & 0xFF) << 8) | ((port >> 8) & 0xFF)
    NumPut("ushort", portNet, addr4, 2)
    NumPut("uint", 0x0100007F, addr4, 4)

    if DllCall("ws2_32\connect", "ptr", sock, "ptr", addr4, "int", 16, "int") = 0
        return sock

    if DllCall("ws2_32\WSAGetLastError", "int") != 10035 {
        DllCall("ws2_32\closesocket", "ptr", sock)
        return -1
    }

    ptrOffset := (A_PtrSize = 8) ? 8 : 4
    setSize := ptrOffset + (A_PtrSize * 64)
    writeFds := Buffer(setSize, 0)
    exceptFds := Buffer(setSize, 0)
    NumPut("uint", 1, writeFds, 0)
    NumPut("ptr", sock, writeFds, ptrOffset)
    NumPut("uint", 1, exceptFds, 0)
    NumPut("ptr", sock, exceptFds, ptrOffset)

    tv := Buffer(8, 0)
    NumPut("int", timeoutMs // 1000, tv, 0)
    NumPut("int", Mod(timeoutMs, 1000) * 1000, tv, 4)

    sel := DllCall("ws2_32\select", "int", 0, "ptr", 0, "ptr", writeFds, "ptr", exceptFds, "ptr", tv, "int")
    if sel <= 0 || NumGet(writeFds, 0, "uint") = 0 {
        DllCall("ws2_32\closesocket", "ptr", sock)
        return -1
    }

    errBuf := Buffer(4, 0)
    errLen := 4
    if DllCall("ws2_32\getsockopt", "ptr", sock, "int", 0xFFFF, "int", 0x1007, "ptr", errBuf, "int*", &errLen, "int") != 0
        || NumGet(errBuf, 0, "int") != 0 {
        DllCall("ws2_32\closesocket", "ptr", sock)
        return -1
    }

    return sock
}

IsTcpPortListening(port, timeoutMs := 120) {
    wsaData := Buffer(512, 0)
    if DllCall("ws2_32\WSAStartup", "ushort", 0x0202, "ptr", wsaData, "int") != 0
        return false

    listening := false
    sock := -1
    try {
        sock := ConnectTcpNonBlocking(port, timeoutMs)
        if sock != -1
            listening := true
    } finally {
        if sock != -1
            DllCall("ws2_32\closesocket", "ptr", sock)
        DllCall("ws2_32\WSACleanup")
    }
    return listening
}

FindFreePort(startPort, maxAttempts := 50, usedPorts := "") {
    port := startPort
    loop maxAttempts {
        isReserved := IsObject(usedPorts) && usedPorts.Has(port)
        if !isReserved && IsTcpPortFree(port)
            return port
        port++
    }
    return 0
}

; ============================================================
; НАЛАШТУВАННЯ
; ============================================================

LoadSettings() {
    global Language, CurPHP, BaseDir, AvailableLanguages

    settingsFile := BaseDir "\settings.ini"
    savedLanguage := IniRead(settingsFile, "General", "Language", "")

    languageFound := false

    for lang in AvailableLanguages {
        if savedLanguage = lang.code {
            Language := savedLanguage
            languageFound := true
            break
        }
    }

    if !languageFound {
        systemLanguage := SubStr(A_Language, 3, 2)
        Language := systemLanguage = "22" ? "uk" : "en"
    }

    savedPHP := IniRead(settingsFile, "General", "PHP", "8.5")

    if savedPHP = "7.4" || savedPHP = "8.5"
        CurPHP := savedPHP
}

SetLanguage(lang) {
    global Language, BaseDir, AvailableLanguages

    languageFound := false

    for item in AvailableLanguages {
        if lang = item.code {
            languageFound := true
            break
        }
    }

    if !languageFound
        return

    Language := lang

    SafeIniWrite(lang, BaseDir "\settings.ini", "General", "Language")

    UpdateMenu()
    try BuildStartPage(false)
}

; ============================================================
; ВИБІР МОВИ
; ============================================================

ShowLanguageSelector(*) {
    global Language, AvailableLanguages, LanguageGuiRef

    if IsObject(LanguageGuiRef) {
        try LanguageGuiRef.Destroy()
        LanguageGuiRef := 0
    }

    languageNames := []
    selectedIndex := 1

    for index, lang in AvailableLanguages {
        languageNames.Push(lang.name)

        if lang.code = Language
            selectedIndex := index
    }

    languageGui := Gui(
        "+AlwaysOnTop +ToolWindow",
        L("Вибір мови", "Language selection")
    )
    LanguageGuiRef := languageGui

    languageGui.SetFont("s10", "Segoe UI")

    languageGui.AddText(
        "w280",
        L("Оберіть мову інтерфейсу:", "Select interface language:")
    )

    languageList := languageGui.AddListBox("w280 r6", languageNames)
    languageList.Choose(selectedIndex)

    applyButton := languageGui.AddButton("Default w130", L("Застосувати", "Apply"))
    cancelButton := languageGui.AddButton("x+10 w130", L("Скасувати", "Cancel"))

    applyButton.OnEvent(
        "Click",
        (*) => ApplyLanguageSelection(languageList.Value, languageGui)
    )

    cancelButton.OnEvent("Click", (*) => CloseLanguageGui())
    languageGui.OnEvent("Close", (*) => CloseLanguageGui())

    languageGui.Show("AutoSize Center")
}

CloseLanguageGui() {
    global LanguageGuiRef
    if IsObject(LanguageGuiRef) {
        try LanguageGuiRef.Destroy()
        LanguageGuiRef := 0
    }
}

ApplyLanguageSelection(selectedIndex, languageGui) {
    global AvailableLanguages

    if selectedIndex < 1 || selectedIndex > AvailableLanguages.Length
        return

    SetLanguage(AvailableLanguages[selectedIndex].code)
    CloseLanguageGui()
}

; ============================================================
; ВИБІР PHP
; ============================================================

SetPHP(version) {
    global CurPHP, BaseDir

    if version != "7.4" && version != "8.5"
        return

    if CurPHP = version
        return

    prevPHP := CurPHP
    CurPHP := version
    UpdatePaths()

    if !FileExist(PhpExe) {
        CurPHP := prevPHP
        UpdatePaths()
        MsgBox(
            L("Не знайдено PHP " version ":`n", "PHP " version " not found:`n") . PhpExe,
            "UAServer",
            "Iconx"
        )
        UpdateMenu()
        return
    }

    SafeIniWrite(version, BaseDir "\settings.ini", "General", "PHP")
    SafeIniWrite("", BaseDir "\settings.ini", "Cache", "ConfigSig")
    StartServer()
}

; ============================================================
; ШЛЯХИ
; ============================================================

CanUseWorkTempDir(candidateDir) {
    if HasNonAscii(PortableIniPath(candidateDir))
        return false

    try {
        if !DirExist(candidateDir)
            DirCreate(candidateDir)
        if !DirExist(candidateDir "\session")
            DirCreate(candidateDir "\session")
        if !DirExist(candidateDir "\opcache")
            DirCreate(candidateDir "\opcache")

        probe := candidateDir "\.probe_" A_TickCount
        f := FileOpen(probe, "w", "UTF-8-RAW")
        f.Write("1")
        f.Close()
        FileDelete(probe)
        return true
    } catch {
        return false
    }
}

UpdatePaths() {
    global BaseDir, CurPHP, CachedWorkTmpKey, CachedWorkTmpDir
    global NginxDir, PhpDir, MysqlDir, PhpMyAdminDir
    global WwwDir, TmpDir, WorkTmpDir, LogsDir, HomeDir, CaCertFile
    global StartDir, StartPage
    global NginxExe, PhpExe, MysqlExe, MysqlAdminExe, MysqlClientExe
    global NginxConf, PhpIni, MysqlIni, MysqlPidFile, SyncTriggerFile

    NginxDir := BaseDir "\bin\nginx"

    phpFolder := CurPHP = "8.5" ? "php85" : "php74"
    PhpDir := BaseDir "\bin\" phpFolder

    MysqlDir := BaseDir "\bin\mysql"
    PhpMyAdminDir := BaseDir "\bin\phpmyadmin"

    WwwDir := BaseDir "\www"
    TmpDir := BaseDir "\tmp"
    LogsDir := BaseDir "\logs"

    if CachedWorkTmpKey = BaseDir && CachedWorkTmpDir != "" {
        WorkTmpDir := CachedWorkTmpDir
    } else {
        WorkTmpDir := TmpDir
        if IsRemovableDrive() {
            usbSuffix := RegExReplace(BaseDir, "[^A-Za-z0-9]", "_")
            if StrLen(usbSuffix) > 20
                usbSuffix := SubStr(usbSuffix, -20)
            cleanTemp := (!HasNonAscii(A_Temp) && InStr(A_Temp, "~")) ? GetLongPath(A_Temp) : A_Temp
            if HasNonAscii(cleanTemp)
                cleanTemp := A_Temp
            usbWork := RTrim(cleanTemp, "\/") "\UAServer_Work_" usbSuffix
            if CanUseWorkTempDir(usbWork)
                WorkTmpDir := usbWork
        }
        CachedWorkTmpKey := BaseDir
        CachedWorkTmpDir := WorkTmpDir
    }

    HomeDir := WwwDir "\_uaserver-home"
    CaCertFile := BaseDir "\app\cacert.pem"

    StartDir := BaseDir "\start"
    StartPage := StartDir "\index.html"

    NginxExe := NginxDir "\nginx.exe"
    PhpExe := PhpDir "\php-cgi.exe"

    MysqlExe := FileExist(MysqlDir "\bin\mysqld.exe")
        ? MysqlDir "\bin\mysqld.exe"
        : MysqlDir "\bin\mariadbd.exe"

    MysqlAdminExe := FileExist(MysqlDir "\bin\mysqladmin.exe")
        ? MysqlDir "\bin\mysqladmin.exe"
        : MysqlDir "\bin\mariadb-admin.exe"

    MysqlClientExe := FileExist(MysqlDir "\bin\mysql.exe")
        ? MysqlDir "\bin\mysql.exe"
        : MysqlDir "\bin\mariadb.exe"

    NginxConf := NginxDir "\conf\nginx.conf"
    PhpIni := PhpDir "\php.ini"
    MysqlIni := MysqlDir "\my.ini"
    MysqlPidFile := LogsDir "\mysqld.pid"
    SyncTriggerFile := A_Temp "\uaserver_sync_" RegExReplace(BaseDir, "[^A-Za-z0-9]", "_") ".trigger"
}

CreateDirs() {
    global TmpDir, WorkTmpDir, LogsDir, WwwDir, HomeDir
    global NginxDir, StartDir, PhpMyAdminDir

    dirs := [
        TmpDir,
        WorkTmpDir,
        WorkTmpDir "\session",
        WorkTmpDir "\opcache",
        LogsDir,
        WwwDir,
        HomeDir,
        NginxDir "\logs",
        NginxDir "\temp",
        NginxDir "\temp\client_body_temp",
        NginxDir "\temp\fastcgi_temp",
        NginxDir "\temp\proxy_temp",
        PhpMyAdminDir "\tmp",
        StartDir
    ]

    for dir in dirs {
        if !DirExist(dir)
            DirCreate(dir)
    }
}

; ============================================================
; PHP.INI (ПОРТАТИВНИЙ + ШВИДКІСНИЙ JIT + 7.4/8.5 СУМІСНИЙ)
; ============================================================

WritePhpConfig() {
    global PhpDir, PhpIni, WorkTmpDir, LogsDir, CaCertFile, CurPHP, MysqlPort

    if FileExist(PhpIni)
        return RefreshPortablePhpConfig()

    extDir := PortableIniPath(PhpDir "\ext")
    sessionDir := PortableIniPath(WorkTmpDir "\session")
    opcacheDir := PortableIniPath(WorkTmpDir "\opcache")
    tempDir := PortableIniPath(WorkTmpDir)
    errorLog := PortableIniPath(LogsDir "\php_error.log")

    isPhp74 := (CurPHP = "7.4")
    gdLine := FileExist(PhpDir "\ext\php_gd2.dll") ? "extension=gd2" : "extension=gd"
    exifLine := FileExist(PhpDir "\ext\php_exif.dll") ? "extension=exif`n" : ""
    opcacheDll := FileExist(PhpDir "\ext\php_opcache.dll") ? "zend_extension=opcache`n" : ""
    tz := isPhp74 ? "Europe/Kiev" : "Europe/Kyiv"
    errReporting := isPhp74
        ? "E_ALL & ~E_NOTICE & ~E_WARNING & ~E_DEPRECATED & ~E_STRICT"
        : "E_ALL & ~E_NOTICE & ~E_WARNING & ~E_DEPRECATED"
    jitConfig := isPhp74
        ? ""
        : "opcache.jit=disable`nopcache.jit_buffer_size=0`n"

    q := Chr(34)

    conf := "[PHP]`n"
        . "engine = On`n"
        . "short_open_tag = Off`n"
        . "precision = 14`n"
        . "output_buffering = 4096`n"
        . "zlib.output_compression = Off`n"
        . "implicit_flush = Off`n"
        . "serialize_precision = -1`n"
        . "zend.enable_gc = On`n"
        . "expose_php = Off`n"
        . "max_execution_time = 1800`n"
        . "max_input_time = 1800`n"
        . "max_input_vars = 10000`n"
        . "memory_limit = 1024M`n"
        . "realpath_cache_size = 8192K`n"
        . "realpath_cache_ttl = 1800`n"
        . "error_reporting = " errReporting "`n"
        . "display_errors = Off`n"
        . "display_startup_errors = Off`n"
        . "log_errors = On`n"
        . "error_log = " q errorLog q "`n"
        . "variables_order = GPCS`n"
        . "request_order = GP`n"
        . "post_max_size = 1024M`n"
        . "upload_max_filesize = 1024M`n"
        . "upload_tmp_dir = " q tempDir q "`n"
        . "sys_temp_dir = " q tempDir q "`n"
        . "max_file_uploads = 50`n"
        . "file_uploads = On`n"
        . "allow_url_fopen = On`n"
        . "allow_url_include = Off`n"
        . "default_socket_timeout = 1800`n"
        . "cgi.fix_pathinfo = 1`n"
        . "date.timezone = " tz "`n"
        . "mysqli.default_port = " MysqlPort "`n"
        . "mysqlnd.collect_statistics = 0`n"
        . "session.save_handler = files`n"
        . "session.save_path = " q sessionDir q "`n"
        . "session.use_strict_mode = 0`n"
        . "session.use_cookies = 1`n"
        . "session.use_only_cookies = 1`n"
        . "session.name = PHPSESSID`n"
        . "session.auto_start = 0`n"
        . "session.cookie_lifetime = 0`n"
        . "session.cookie_path = /`n"
        . "session.gc_probability = 1`n"
        . "session.gc_divisor = 1000`n"
        . "session.gc_maxlifetime = 1440`n"
        . "extension_dir = " q extDir q "`n"
        . opcacheDll
        . "extension=curl`n"
        . gdLine "`n"
        . "extension=mbstring`n"
        . exifLine
        . "extension=openssl`n"
        . "extension=zip`n"
        . "extension=fileinfo`n"
        . "extension=intl`n"
        . "extension=mysqli`n"
        . "extension=pdo_mysql`n"
        . "opcache.enable=1`n"
        . "opcache.enable_cli=1`n"
        . "opcache.memory_consumption=96`n"
        . "opcache.interned_strings_buffer=16`n"
        . "opcache.max_accelerated_files=32531`n"
        . "opcache.revalidate_freq=2`n"
        . "opcache.file_cache=" q opcacheDir q "`n"
        . "opcache.file_cache_consistency_checks=1`n"
        . "opcache.validate_timestamps=1`n"
        . jitConfig

    if FileExist(CaCertFile) {
        caPath := PortableIniPath(CaCertFile)
        conf .= "curl.cainfo = " q caPath q "`n"
            . "openssl.cafile = " q caPath q "`n"
    }

    WriteTextFile(PhpIni, conf)
    return true
}

RefreshPortablePhpConfig() {
    global PhpIni, PhpDir, WorkTmpDir, LogsDir, CaCertFile, CurPHP, MysqlPort

    try content := FileRead(PhpIni, "UTF-8")
    catch
        return false

    extDir := PortableIniPath(PhpDir "\ext")
    sessionDir := PortableIniPath(WorkTmpDir "\session")
    opcacheDir := PortableIniPath(WorkTmpDir "\opcache")
    tempDir := PortableIniPath(WorkTmpDir)
    errorLog := PortableIniPath(LogsDir "\php_error.log")
    hasCa := FileExist(CaCertFile)
    caPath := hasCa ? PortableIniPath(CaCertFile) : ""

    hasGd2 := FileExist(PhpDir "\ext\php_gd2.dll")
    hasExif := FileExist(PhpDir "\ext\php_exif.dll")
    hasOpcacheDll := FileExist(PhpDir "\ext\php_opcache.dll")
    isPhp74 := (CurPHP = "7.4")

    lines := StrSplit(content, "`n", "`r")
    newLines := []

    foundExtension := false
    foundSession := false
    foundError := false
    foundUploadTmp := false
    foundSysTmp := false
    foundMysqlPort := false
    foundCurlCa := false
    foundSslCa := false
    foundOpcacheZend := false
    foundRealpath := false
    foundRealpathTtl := false
    foundOpcacheFile := false
    foundOpcacheChecks := false
    foundJit := false
    foundJitBuf := false
    foundExif := false

    for line in lines {
        trimmed := Trim(line)

        if RegExMatch(trimmed, "i)^extension_dir\s*=") {
            newLines.Push('extension_dir = "' extDir '"')
            foundExtension := true
        } else if RegExMatch(trimmed, "i)^session\.save_path\s*=") {
            newLines.Push('session.save_path = "' sessionDir '"')
            foundSession := true
        } else if RegExMatch(trimmed, "i)^error_log\s*=") {
            newLines.Push('error_log = "' errorLog '"')
            foundError := true
        } else if RegExMatch(trimmed, "i)^upload_tmp_dir\s*=") {
            newLines.Push('upload_tmp_dir = "' tempDir '"')
            foundUploadTmp := true
        } else if RegExMatch(trimmed, "i)^sys_temp_dir\s*=") {
            newLines.Push('sys_temp_dir = "' tempDir '"')
            foundSysTmp := true
        } else if RegExMatch(trimmed, "i)^mysqli\.default_port\s*=") {
            newLines.Push('mysqli.default_port = ' MysqlPort)
            foundMysqlPort := true
        } else if RegExMatch(trimmed, "i)^realpath_cache_size\s*=") {
            newLines.Push('realpath_cache_size = 8192K')
            foundRealpath := true
        } else if RegExMatch(trimmed, "i)^realpath_cache_ttl\s*=") {
            newLines.Push('realpath_cache_ttl = 1800')
            foundRealpathTtl := true
        } else if RegExMatch(trimmed, "i)^session\.gc_divisor\s*=") {
            newLines.Push('session.gc_divisor = 1000')
        } else if RegExMatch(trimmed, "i)^opcache\.memory_consumption\s*=") {
            newLines.Push('opcache.memory_consumption=96')
        } else if RegExMatch(trimmed, "i)^opcache\.max_accelerated_files\s*=") {
            newLines.Push('opcache.max_accelerated_files=32531')
        } else if RegExMatch(trimmed, "i)^opcache\.file_cache\s*=") {
            newLines.Push('opcache.file_cache="' opcacheDir '"')
            foundOpcacheFile := true
        } else if RegExMatch(trimmed, "i)^opcache\.file_cache_consistency_checks\s*=") {
            newLines.Push('opcache.file_cache_consistency_checks=1')
            foundOpcacheChecks := true
        } else if RegExMatch(trimmed, "i)^opcache\.jit\s*=") {
            if !isPhp74 {
                newLines.Push('opcache.jit=disable')
                foundJit := true
            }
        } else if RegExMatch(trimmed, "i)^opcache\.jit_buffer_size\s*=") {
            if !isPhp74 {
                newLines.Push('opcache.jit_buffer_size=0')
                foundJitBuf := true
            }
        } else if hasCa && RegExMatch(trimmed, "i)^curl\.cainfo\s*=") {
            newLines.Push('curl.cainfo = "' caPath '"')
            foundCurlCa := true
        } else if hasCa && RegExMatch(trimmed, "i)^openssl\.cafile\s*=") {
            newLines.Push('openssl.cafile = "' caPath '"')
            foundSslCa := true
        } else if hasGd2 && RegExMatch(trimmed, "i)^extension\s*=\s*gd\s*$") {
            newLines.Push("extension=gd2")
        } else if !hasGd2 && RegExMatch(trimmed, "i)^extension\s*=\s*gd2\s*$") {
            newLines.Push("extension=gd")
        } else if RegExMatch(trimmed, "i)^extension\s*=\s*exif\s*$") {
            if hasExif {
                newLines.Push("extension=exif")
                foundExif := true
            }
        } else if RegExMatch(trimmed, "i)^zend_extension\s*=\s*(php_)?opcache(\.dll)?\s*$") {
            if hasOpcacheDll {
                newLines.Push("zend_extension=opcache")
                foundOpcacheZend := true
            }
        } else if !isPhp74 && RegExMatch(trimmed, "i)^error_reporting\s*=.*~E_STRICT") {
            fixedErr := RegExReplace(trimmed, "\s*&\s*~E_STRICT", "")
            newLines.Push(fixedErr)
        } else if isPhp74 && RegExMatch(trimmed, "i)^date\.timezone\s*=\s*Europe/Kyiv\s*$") {
            newLines.Push("date.timezone = Europe/Kiev")
        } else {
            newLines.Push(line)
        }
    }

    if !foundExtension
        newLines.Push('extension_dir = "' extDir '"')
    if !foundSession
        newLines.Push('session.save_path = "' sessionDir '"')
    if !foundError
        newLines.Push('error_log = "' errorLog '"')
    if !foundUploadTmp
        newLines.Push('upload_tmp_dir = "' tempDir '"')
    if !foundSysTmp
        newLines.Push('sys_temp_dir = "' tempDir '"')
    if !foundMysqlPort
        newLines.Push('mysqli.default_port = ' MysqlPort)
    if !foundRealpath
        newLines.Push('realpath_cache_size = 8192K')
    if !foundRealpathTtl
        newLines.Push('realpath_cache_ttl = 1800')
    if hasExif && !foundExif
        newLines.Push('extension=exif')
    if hasOpcacheDll && !foundOpcacheZend
        newLines.Push('zend_extension=opcache')
    if !foundOpcacheFile
        newLines.Push('opcache.file_cache="' opcacheDir '"')
    if !foundOpcacheChecks
        newLines.Push('opcache.file_cache_consistency_checks=1')
    if !isPhp74 && !foundJit
        newLines.Push('opcache.jit=disable')
    if !isPhp74 && !foundJitBuf
        newLines.Push('opcache.jit_buffer_size=0')
    if hasCa && !foundCurlCa
        newLines.Push('curl.cainfo = "' caPath '"')
    if hasCa && !foundSslCa
        newLines.Push('openssl.cafile = "' caPath '"')

    updated := ""
    for line in newLines
        updated .= line "`n"

    try {
        WriteTextFile(PhpIni, updated)
        return true
    } catch {
        return false
    }
}

OpenPhpIni(*) {
    global PhpIni, PhpDir

    if !FileExist(PhpIni) {
        if !WritePhpConfig() {
            MsgBox(L("Не вдалося створити php.ini.", "Unable to create php.ini."), "UAServer", "Iconx")
            return
        }
    }

    try {
        Run('notepad.exe "' PhpIni '"', PhpDir)
    } catch as err {
        MsgBox(
            L("Не вдалося відкрити php.ini:`n", "Unable to open php.ini:`n") . err.Message,
            "UAServer",
            "Iconx"
        )
    }
}

; ============================================================
; MYSQL / MARIADB CONFIG (MARIADB 12 СУМІСНИЙ + МАКСИМАЛЬНА ШВИДКІСТЬ)
; ============================================================

WriteMysqlConfig() {
    global MysqlDir, MysqlIni, MysqlPort, MysqlPidFile
    global WorkTmpDir, LogsDir

    basePath := PortableIniPath(MysqlDir)
    dataPath := PortableIniPath(MysqlDir "\data")
    tempPath := PortableIniPath(WorkTmpDir)
    logPath := PortableIniPath(LogsDir "\mysql_error.log")
    pidPath := PortableIniPath(MysqlPidFile)

    if HasNonAscii(basePath) || HasNonAscii(dataPath) || HasNonAscii(tempPath) || HasNonAscii(logPath) {
        basePath := "."
        dataPath := "data"
        tempPath := "../../tmp"
        logPath := "../../logs/mysql_error.log"
        pidPath := "../../logs/mysqld.pid"
    }

    isUsb := IsRemovableDrive()
    poolSize := isUsb ? "64M" : "128M"

    ; Безпечний розмір redo-логу: 16M для нових баз або збереження існуючого розміру ib_logfile0
    redoLogSize := "16M"
    existingLog := MysqlDir "\data\ib_logfile0"
    if FileExist(existingLog) {
        try {
            sz := FileGetSize(existingLog)
            if sz >= 16777216
                redoLogSize := Round(sz / 1048576) "M"
        } catch {
        }
    }

    q := Chr(34)

    conf := "[client]`n"
        . "port=" MysqlPort "`n"
        . "default-character-set=utf8mb4`n"
        . "`n"
        . "[mysql]`n"
        . "default-character-set=utf8mb4`n"
        . "`n"
        . "[mysqld]`n"
        . "port=" MysqlPort "`n"
        . "basedir=" q basePath q "`n"
        . "datadir=" q dataPath q "`n"
        . "tmpdir=" q tempPath q "`n"
        . "pid-file=" q pidPath q "`n"
        . "log_error=" q logPath q "`n"
        . "skip-log-bin`n"
        . "skip-name-resolve`n"
        . "skip-external-locking`n"
        . "max_connect_errors=100000`n"
        . "character-set-server=utf8mb4`n"
        . "collation-server=utf8mb4_unicode_ci`n"
        . "max_connections=100`n"
        . "max_allowed_packet=256M`n"
        . "local_infile=1`n"
        . "key_buffer_size=16M`n"
        . "aria_pagecache_buffer_size=16M`n"
        . "sort_buffer_size=2M`n"
        . "join_buffer_size=2M`n"
        . "read_buffer_size=1M`n"
        . "tmp_table_size=64M`n"
        . "max_heap_table_size=64M`n"
        . "table_open_cache=1200`n"
        . "table_definition_cache=800`n"
        . "thread_cache_size=16`n"
        . "default_storage_engine=InnoDB`n"
        . "innodb_buffer_pool_size=" poolSize "`n"
        . "innodb_log_file_size=" redoLogSize "`n"
        . "innodb_log_buffer_size=8M`n"
        . "innodb_flush_log_at_trx_commit=2`n"
        . "innodb_doublewrite=0`n"
        . "innodb_io_capacity=2000`n"
        . "innodb_read_io_threads=4`n"
        . "innodb_write_io_threads=4`n"
        . "innodb_lock_wait_timeout=50`n"
        . "innodb_buffer_pool_load_at_startup=OFF`n"
        . "innodb_buffer_pool_dump_at_shutdown=OFF`n"
        . "performance_schema=OFF`n"
        . "sql_mode=NO_ENGINE_SUBSTITUTION`n"

    WriteTextFile(MysqlIni, conf)
}

; ============================================================
; PHPMYADMIN CONFIG
; ============================================================

EnsurePhpMyAdminConfig() {
    global PhpMyAdminDir, MysqlPort

    configPath := PhpMyAdminDir "\config.inc.php"
    if !DirExist(PhpMyAdminDir)
        return

    if !DirExist(PhpMyAdminDir "\tmp")
        try DirCreate(PhpMyAdminDir "\tmp")

    conf := "<?php`n"
        . "declare(strict_types=1);`n"
        . "$cfg['blowfish_secret'] = 'uaserver_secret_key_32_chars_long!!!';`n"
        . "$cfg['TempDir'] = './tmp/';`n"
        . "$i = 0;`n"
        . "$i++;`n"
        . "$cfg['Servers'][$i]['auth_type'] = 'config';`n"
        . "$cfg['Servers'][$i]['user'] = 'root';`n"
        . "$cfg['Servers'][$i]['password'] = '';`n"
        . "$cfg['Servers'][$i]['AllowNoPassword'] = true;`n"
        . "$cfg['Servers'][$i]['host'] = '127.0.0.1';`n"
        . "$cfg['Servers'][$i]['port'] = '" MysqlPort "';`n"
        . "$cfg['Servers'][$i]['compress'] = false;`n"
        . "$cfg['CookieSecure'] = false;`n"
        . "$cfg['DefaultLang'] = 'uk';`n"

    if FileExist(configPath) {
        try {
            existing := FileRead(configPath, "UTF-8")
            updated := existing
            if RegExMatch(updated, "\$cfg\['Servers'\]\[\$i\]\['port'\]")
                updated := RegExReplace(updated, "\$cfg\['Servers'\]\[\$i\]\['port'\]\s*=\s*[^;]+;", "$$cfg['Servers'][$$i]['port'] = '" MysqlPort "';")
            else if InStr(updated, "['host']")
                updated := RegExReplace(updated, "(\$cfg\['Servers'\]\[\$i\]\['host'\]\s*=[^;]+;)", "$1`n$$cfg['Servers'][$$i]['port'] = '" MysqlPort "';")

            if !InStr(updated, "['TempDir']")
                updated .= "`n$cfg['TempDir'] = './tmp/';`n"

            if updated != existing
                WriteTextFile(configPath, updated)
            return
        } catch {
        }
    }

    WriteTextFile(configPath, conf)
}

; ============================================================
; NGINX CONFIG (IPv4 + IPv6 БЕЗ ЗАТРИМКИ LOCALHOST + КЕШ)
; ============================================================

UseRelativeNginxPaths() {
    global NginxDir, WwwDir, LogsDir, PhpMyAdminDir
    return HasNonAscii(PortableIniPath(NginxDir))
        || HasNonAscii(PortableIniPath(WwwDir))
        || HasNonAscii(PortableIniPath(LogsDir))
        || HasNonAscii(PortableIniPath(PhpMyAdminDir))
}

WriteNginxConfig(enableIpv6 := false) {
    global NginxDir, WwwDir, LogsDir, PhpMyAdminDir
    global NginxConf, CurPort, PhpWorkers

    useRel := UseRelativeNginxPaths()

    logsPath := useRel ? "../../logs" : PortableIniPath(LogsDir)
    mimePath := useRel ? "conf/mime.types" : PortableIniPath(NginxDir "\conf\mime.types")
    fastcgiPath := useRel ? "conf/fastcgi_params" : PortableIniPath(NginxDir "\conf\fastcgi_params")
    rootPath := useRel ? "../../www" : PortableIniPath(WwwDir)
    pmaPath := useRel ? "../phpmyadmin" : PortableIniPath(PhpMyAdminDir)
    pidPath := useRel ? "logs/nginx.pid" : PortableIniPath(NginxDir "\logs\nginx.pid")

    upstreamServers := ""
    for worker in PhpWorkers
        upstreamServers .= "        server 127.0.0.1:" worker.port " max_fails=2 fail_timeout=3s;`n"

    ipv6Listen := enableIpv6 ? "        listen [::]:" CurPort ";`n" : ""

    q := Chr(34)

    conf := "worker_processes 1;`n"
        . "pid " q pidPath q ";`n"
        . "error_log " q logsPath "/nginx_error.log" q " warn;`n"
        . "`n"
        . "events {`n"
        . "    worker_connections 1024;`n"
        . "}`n"
        . "`n"
        . "http {`n"
        . "    include " q mimePath q ";`n"
        . "    default_type application/octet-stream;`n"
        . "    charset utf-8;`n"
        . "    sendfile off;`n"
        . "    tcp_nodelay on;`n"
        . "    keepalive_timeout 65;`n"
        . "    keepalive_requests 1000;`n"
        . "    client_max_body_size 1024M;`n"
        . "    client_body_buffer_size 16M;`n"
        . "    client_header_buffer_size 16k;`n"
        . "    large_client_header_buffers 4 32k;`n"
        . "    client_body_timeout 1800;`n"
        . "    send_timeout 1800;`n"
        . "    access_log off;`n"
        . "    log_not_found off;`n"
        . "    open_file_cache off;`n"
        . "    gzip off;`n"
        . "    client_body_temp_path " q "temp/client_body_temp" q ";`n"
        . "    fastcgi_temp_path " q "temp/fastcgi_temp" q ";`n"
        . "    proxy_temp_path " q "temp/proxy_temp" q ";`n"
        . "`n"
        . "    upstream php_upstream {`n"
        . "        least_conn;`n"
        . upstreamServers
        . "    }`n"
        . "`n"
        . "    server {`n"
        . "        listen " CurPort ";`n"
        . ipv6Listen
        . "        server_name localhost 127.0.0.1;`n"
        . "        root " q rootPath q ";`n"
        . "        index index.php index.html index.htm;`n"
        . "        autoindex on;`n"
        . "`n"
        . "        location = / {`n"
        . "            rewrite ^ /_uaserver-home/index.html last;`n"
        . "        }`n"
        . "`n"
        . "        location = /phpmyadmin {`n"
        . "            return 301 /phpmyadmin/;`n"
        . "        }`n"
        . "`n"
        . "        location /phpmyadmin/ {`n"
        . "            alias " q pmaPath "/" q ";`n"
        . "            index index.php;`n"
        . "        }`n"
        . "`n"
        . "        location ~* ^/phpmyadmin/(.+\.php)$ {`n"
        . "            alias " q pmaPath "/$1" q ";`n"
        . "            fastcgi_pass php_upstream;`n"
        . "            fastcgi_next_upstream error timeout;`n"
        . "            fastcgi_connect_timeout 3s;`n"
        . "            fastcgi_index index.php;`n"
        . "            include " q fastcgiPath q ";`n"
        . "            fastcgi_param SCRIPT_FILENAME $request_filename;`n"
        . "            fastcgi_read_timeout 1800;`n"
        . "            fastcgi_buffers 32 32k;`n"
        . "            fastcgi_buffer_size 64k;`n"
        . "            fastcgi_busy_buffers_size 128k;`n"
        . "        }`n"
        . "`n"
        . "        location ~ \.php$ {`n"
        . "            try_files $uri =404;`n"
        . "            fastcgi_pass php_upstream;`n"
        . "            fastcgi_next_upstream error timeout;`n"
        . "            fastcgi_connect_timeout 3s;`n"
        . "            fastcgi_index index.php;`n"
        . "            include " q fastcgiPath q ";`n"
        . "            fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;`n"
        . "            fastcgi_read_timeout 1800;`n"
        . "            fastcgi_buffers 32 32k;`n"
        . "            fastcgi_buffer_size 64k;`n"
        . "            fastcgi_busy_buffers_size 128k;`n"
        . "        }`n"
        . "`n"
        . "        location / {`n"
        . "            try_files $uri $uri/ @site_fallback;`n"
        . "        }`n"
        . "`n"
        . "        location @site_fallback {`n"
        . "            rewrite ^/([^/]+)/(.*)$ /$1/index.php?$args last;`n"
        . "            return 404;`n"
        . "        }`n"
        . "`n"
        . "        location ~ /\. {`n"
        . "            deny all;`n"
        . "        }`n"
        . "    }`n"
        . "}`n"

    WriteTextFile(NginxConf, conf)
}

GetNginxCliArgs() {
    global NginxDir, NginxConf

    if UseRelativeNginxPaths()
        return '-c conf/nginx.conf'

    prefix := PortableIniPath(NginxDir) "/"
    confPath := PortableIniPath(NginxConf)
    return '-p "' prefix '" -c "' confPath '"'
}

; ============================================================
; MYSQL: ПЕРША ІНІЦІАЛІЗАЦІЯ НА ПОТОЧНОМУ ДИСКУ
; ============================================================

EnsureMysqlData() {
    global MysqlDir, MysqlPort

    dataDir := MysqlDir "\data"
    systemTables := dataDir "\mysql"

    if DirExist(systemTables)
        return true

    hasFiles := false
    if DirExist(dataDir) {
        loop files dataDir "\*", "FD" {
            hasFiles := true
            break
        }
    } else {
        DirCreate(dataDir)
    }

    if hasFiles {
        throw Error(
            L(
                "У папці MariaDB є файли, але немає системної папки mysql.`nІніціалізацію зупинено для захисту даних: ",
                "MariaDB data folder contains files, but system 'mysql' folder is missing.`nInitialization stopped to protect data: "
            ) . dataDir
        )
    }

    installerExe := MysqlDir "\bin\mariadb-install-db.exe"
    if !FileExist(installerExe)
        installerExe := MysqlDir "\bin\mysql_install_db.exe"

    if !FileExist(installerExe) {
        throw Error(
            L("Не знайдено програму ініціалізації MariaDB: ", "MariaDB installer executable not found: ")
            . installerExe
        )
    }

    try TrayTip(
        L(
            "Перший запуск: ініціалізація бази даних MariaDB (10–30 с)...",
            "First run: initializing MariaDB database (10–30 s)..."
        ),
        "UAServer Free",
        1
    )
    safeInstallerExe := PortableWinPath(installerExe)
    safeMysqlDir := PortableWinPath(MysqlDir)
    command := '"' safeInstallerExe '" --datadir=data --port=' MysqlPort ' --silent'
    result := RunWait(command, safeMysqlDir, "Hide")

    if result != 0 || !DirExist(systemTables) {
        try {
            loop files dataDir "\*", "FD" {
                if InStr(A_LoopFileAttrib, "D")
                    DirDelete(A_LoopFileFullPath, true)
                else
                    FileDelete(A_LoopFileFullPath)
            }
        } catch {
        }

        throw Error(
            L("Не вдалося створити системні таблиці MariaDB.", "Failed to initialize MariaDB system tables.")
            . "`n" L("Код завершення: ", "Exit code: ") . result
            . "`n" L("Каталог: ", "Folder: ") . dataDir
        )
    }

    if FileExist(dataDir "\my.ini")
        try FileDelete(dataDir "\my.ini")

    return true
}

; ============================================================
; ДІАГНОСТИКА ЗАПУСКУ ТА ЖУРНАЛИ
; ============================================================

WriteStartupLog(message) {
    global LogsDir
    try {
        if !DirExist(LogsDir)
            DirCreate(LogsDir)
        FileAppend(
            FormatTime(, "yyyy-MM-dd HH:mm:ss") " | " message "`r`n",
            LogsDir "\uaserver_startup.log",
            "UTF-8"
        )
    } catch {
    }
}

GetLogFileSize(logPath) {
    if !FileExist(logPath)
        return 0
    try return FileGetSize(logPath)
    catch
        return 0
}

ReadLogSinceOffset(logPath, startOffset := 0) {
    if !FileExist(logPath)
        return ""
    try {
        curSize := FileGetSize(logPath)
        if curSize <= startOffset
            return ""
        f := FileOpen(logPath, "r", "UTF-8-RAW")
        if startOffset > 0
            f.Seek(startOffset, 0)
        toRead := Min(curSize - startOffset, 65536)
        chunk := f.Read(toRead)
        f.Close()

        lines := StrSplit(chunk, "`n", "`r")
        idx := lines.Length
        while idx >= 1 {
            line := Trim(lines[idx])
            if line != "" && (InStr(line, "[ERROR]") || InStr(line, "[emerg]") || InStr(line, "[error]") || InStr(line, "[crit]"))
                return line
            idx--
        }
        idx := lines.Length
        while idx >= 1 {
            line := Trim(lines[idx])
            if line != ""
                return line
            idx--
        }
    } catch {
    }
    return ""
}

ReadLastLogLine(logPath) {
    if !FileExist(logPath)
        return ""
    try {
        sz := FileGetSize(logPath)
        return ReadLogSinceOffset(logPath, sz > 32768 ? sz - 32768 : 0)
    } catch {
    }
    return ""
}

CleanupStaleTempFiles() {
    global TmpDir, WorkTmpDir, MysqlPidFile, SyncTriggerFile

    for dir in [TmpDir, WorkTmpDir] {
        if DirExist(dir) {
            try {
                loop files dir "\ib*.tmp"
                    FileDelete(A_LoopFileFullPath)
            } catch {
            }
        }
    }

    if FileExist(MysqlPidFile)
        try FileDelete(MysqlPidFile)
    if FileExist(SyncTriggerFile)
        try FileDelete(SyncTriggerFile)
}

; ============================================================
; ПОШУК ПРОЦЕСІВ САМЕ ЦЬОГО UASERVER (WIN32 API БЕЗ WMI)
; ============================================================

FindProcessesByDir(exeNames, folderPath) {
    matches := []
    normFolder := NormalizeComparePath(folderPath)
    if normFolder = ""
        return matches

    targetNames := Map()
    for name in exeNames
        targetNames[StrLower(name)] := true

    hSnap := DllCall("CreateToolhelp32Snapshot", "uint", 2, "uint", 0, "ptr")
    if hSnap = -1 || hSnap = 0
        return matches

    try {
        peSize := (A_PtrSize = 8) ? 568 : 556
        nameOffset := (A_PtrSize = 8) ? 44 : 36
        pe := Buffer(peSize, 0)
        NumPut("uint", peSize, pe, 0)

        if !DllCall("Process32FirstW", "ptr", hSnap, "ptr", pe, "int")
            return matches

        folderPrefix := normFolder "\"
        prefixLen := StrLen(folderPrefix)
        pathBuf := Buffer(2048, 0)

        loop {
            exeName := StrGet(pe.Ptr + nameOffset, "UTF-16")
            if targetNames.Has(StrLower(exeName)) {
                pid := NumGet(pe, 8, "uint")
                if pid > 0 {
                    hProc := DllCall("OpenProcess", "uint", 0x1000, "int", 0, "uint", pid, "ptr")
                    if hProc {
                        chars := 1024
                        ok := DllCall("QueryFullProcessImageNameW", "ptr", hProc, "uint", 0, "ptr", pathBuf, "uint*", &chars, "int")
                        DllCall("CloseHandle", "ptr", hProc)
                        if ok && chars > 0 {
                            actualPath := StrGet(pathBuf, chars, "UTF-16")
                            normActual := NormalizeComparePath(actualPath)
                            if SubStr(normActual, 1, prefixLen) = folderPrefix
                                matches.Push({pid: pid, path: normActual, name: exeName})
                        }
                    }
                }
            }
            if !DllCall("Process32NextW", "ptr", hSnap, "ptr", pe, "int")
                break
        }
    } finally {
        DllCall("CloseHandle", "ptr", hSnap)
    }

    return matches
}

FindLocalMysqlPID() {
    global MysqlPID, MysqlPidFile, MysqlDir

    if MysqlPID && ProcessExist(MysqlPID)
        return MysqlPID

    if FileExist(MysqlPidFile) {
        try {
            pidText := Trim(FileRead(MysqlPidFile, "UTF-8"))
            if RegExMatch(pidText, "^\d+$") {
                filePid := Integer(pidText)
                if filePid > 0 && ProcessExist(filePid)
                    return filePid
            }
        } catch {
        }
    }

    found := FindProcessesByDir(["mysqld.exe", "mariadbd.exe"], MysqlDir)
    if found.Length > 0
        return found[1].pid

    return 0
}

; ============================================================
; MYSQL: МИТТЄВА ПЕРЕВІРКА ГОТОВНОСТІ ЧЕРЕЗ WINSOCK2 (< 1 МС)
; ============================================================

TestMysqlHandshake(port) {
    wsaData := Buffer(512, 0)
    if DllCall("ws2_32\WSAStartup", "ushort", 0x0202, "ptr", wsaData, "int") != 0
        return false

    ready := false
    sock := -1
    try {
        sock := ConnectTcpNonBlocking(port, 80)
        if sock != -1 {
            mode := Buffer(4, 0)
            DllCall("ws2_32\ioctlsocket", "ptr", sock, "uint", 0x8004667E, "ptr", mode, "int")

            tv := Buffer(4, 0)
            NumPut("uint", 350, tv, 0)
            DllCall("ws2_32\setsockopt", "ptr", sock, "int", 0xFFFF, "int", 0x1006, "ptr", tv, "int", 4)

            recvBuf := Buffer(64, 0)
            n := DllCall("ws2_32\recv", "ptr", sock, "ptr", recvBuf, "int", 64, "int", 0, "int")
            if n >= 5 && NumGet(recvBuf, 4, "uchar") = 10
                ready := true
        }
    } finally {
        if sock != -1
            DllCall("ws2_32\closesocket", "ptr", sock)
        DllCall("ws2_32\WSACleanup")
    }
    return ready
}

WaitForMysqlReady(timeoutMs := 25000, expectedPid := 0) {
    global MysqlPort

    startedAt := A_TickCount

    while (A_TickCount - startedAt) < timeoutMs {
        if expectedPid && !ProcessExist(expectedPid)
            return false

        if TestMysqlHandshake(MysqlPort)
            return true

        Sleep(25)
    }

    return false
}

; ============================================================
; HTML / URI ДОПОМІЖНІ ФУНКЦІЇ
; ============================================================

HtmlEscape(value) {
    value := StrReplace(value, "&", "&amp;")
    value := StrReplace(value, "<", "&lt;")
    value := StrReplace(value, ">", "&gt;")
    value := StrReplace(value, Chr(34), "&quot;")
    value := StrReplace(value, "'", "&#039;")
    return value
}

UriEncodePath(value) {
    bytes := StrPut(value, "UTF-8") - 1
    buf := Buffer(bytes + 1, 0)
    StrPut(value, buf, "UTF-8")

    encoded := ""
    loop bytes {
        b := NumGet(buf, A_Index - 1, "UChar")
        ch := Chr(b)
        if (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
            || ch = "-" || ch = "_" || ch = "." || ch = "~" {
            encoded .= ch
        } else {
            encoded .= Format("%{:02X}", b)
        }
    }
    return encoded
}

; ============================================================
; СПИСОК САЙТІВ
; ============================================================

GetSiteList() {
    global WwwDir

    sites := []

    if !DirExist(WwwDir)
        return sites

    loop files WwwDir "\*", "D" {
        folder := A_LoopFileName

        if folder = "_uaserver-home" || folder = "tmp" || SubStr(folder, 1, 1) = "."
            continue

        folderPath := WwwDir "\" folder

        if FileExist(folderPath "\index.php")
            || FileExist(folderPath "\index.html")
            || FileExist(folderPath "\index.htm")
            || FileExist(folderPath "\public\index.php") {

            sites.Push({
                name: folder,
                folder: folder
            })
        }
    }

    return sites
}

; ============================================================
; СТАРТОВА СТОРІНКА + ТРИГЕР СИНХРОНІЗАЦІЇ (БЕЗ ЗАЙВИХ HTTP-ЗАПИТІВ)
; ============================================================

EnsureHomeSyncBridge() {
    global HomeDir

    syncPhp := "<?php`n"
        . "header('Content-Type: application/json; charset=utf-8');`n"
        . "$trigger = getenv('UASERVER_SYNC_TRIGGER') ?: (dirname(__DIR__, 2) . '/tmp/sync.trigger');`n"
        . "@file_put_contents($trigger, (string)time());`n"
        . "echo json_encode(['ok' => true]);`n"

    WriteTextFile(HomeDir "\sync-trigger.php", syncPhp)
}

BuildStartPage(fetchRemote := false, startupMs := 0) {
    global HomeDir, Language, AppVersion, AppBuildTag
    global CurPHP, ServerStarted, CurPort, MysqlPort

    EnsureHomeSyncBridge()

    pagePath := HomeDir "\index.html"
    sites := GetSiteList()
    siteHtml := ""

    if sites.Length = 0 {
        siteHtml := Language = "uk"
            ? "<p class='empty'>Поки що немає встановлених сайтів. Помістіть папку сайту (наприклад WordPress чи Joomla) у каталог <b>www\\</b>.</p>"
            : "<p class='empty'>No websites installed yet. Put your site folder (e.g. WordPress or Joomla) into <b>www\\</b>.</p>"
    } else {
        for site in sites {
            safeName := HtmlEscape(site.name)
            safeFolder := UriEncodePath(site.folder)

            siteHtml .= "<a class='site-item' href='/" safeFolder "/'>"
                . "<span class='site-icon'>🌐</span>"
                . "<span>" safeName "</span>"
                . "<span class='site-arrow'>↗</span>"
                . "</a>"
        }
    }

    nginxStatus := L("Працює (порт " CurPort ")", "Running (port " CurPort ")")
    phpStatus := "PHP " CurPHP
    mysqlStatus := L("Працює (порт " MysqlPort ")", "Running (port " MysqlPort ")")

    statusClass := ServerStarted ? "online" : "offline"

    if !ServerStarted {
        nginxStatus := L("Не запущено", "Stopped")
        mysqlStatus := L("Не запущено", "Stopped")
    }

    portSuffix := CurPort = 80 ? "" : ":" CurPort

    pageTitle := L("UAServer — локальний сервер", "UAServer — Local Server")
    headerTitle := L("Локальний сервер працює!", "Your local server is running!")
    headerSubtitle := L(
        "Оптимізовано для WordPress, Joomla, OpenCart та PHP-сайтів",
        "Optimized for WordPress, Joomla, OpenCart and PHP sites"
    )

    sitesTitle := L("Мої локальні сайти", "My local websites")

    serverLabel := ServerStarted
        ? L("СЕРВЕР ЗАПУЩЕНО", "SERVER RUNNING")
        : L("СЕРВЕР ЗУПИНЕНО", "SERVER STOPPED")

    syncBtnLabel := L("🔁 Синхронізувати сервери", "🔁 Sync servers")
    syncNotice := L("Вікно синхронізації відкрито на робочому столі.", "Sync window opened on your desktop.")
    speedLabel := L("⚡ Відповідь:", "⚡ Response:")
    startupLabel := startupMs > 0 ? L(" · Старт: " startupMs " мс", " · Startup: " startupMs " ms") : ""

    html := "<!DOCTYPE html>`n"
        . "<html lang='" Language "'>`n"
        . "<head>`n"
        . "<meta charset='utf-8'>`n"
        . "<meta name='viewport' content='width=device-width,initial-scale=1'>`n"
        . "<title>" pageTitle "</title>`n"
        . "<style>`n"
        . "*{box-sizing:border-box}`n"
        . "body{margin:0;background:#f2f5fa;color:#1e293b;font-family:Segoe UI,Arial,sans-serif}`n"
        . ".top{background:linear-gradient(120deg,#102b4e,#155b91);color:#fff;padding:26px 20px}`n"
        . ".wrap{max-width:1080px;margin:auto}`n"
        . ".brand{display:flex;align-items:center;justify-content:space-between;gap:15px;flex-wrap:wrap}`n"
        . ".brand-name{font-size:21px;font-weight:700;letter-spacing:.3px}`n"
        . ".version{font-size:12px;color:#c7def2}`n"
        . ".badge-group{display:flex;align-items:center;gap:10px;flex-wrap:wrap}`n"
        . ".speed-pill{font-size:12px;font-weight:600;padding:7px 12px;border-radius:30px;background:rgba(255,255,255,.14);color:#e2f1ff}`n"
        . ".badge{font-size:11px;font-weight:700;letter-spacing:1px;padding:8px 13px;border-radius:30px;background:#176b55;color:#fff}`n"
        . ".badge.offline{background:#a33a3a}`n"
        . "h1{font-size:28px;margin:22px 0 6px;font-weight:700}`n"
        . ".subtitle{color:#d2e3f2;font-size:14px;margin:0}`n"
        . ".main{max-width:1080px;margin:22px auto;padding:0 18px}`n"
        . ".grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px}`n"
        . ".card{background:#fff;border:1px solid #e4eaf1;border-radius:12px;padding:17px;box-shadow:0 3px 10px rgba(20,45,75,.04)}`n"
        . ".card-head{display:flex;align-items:center;gap:11px;font-weight:700;font-size:15px}`n"
        . ".ico{width:36px;height:36px;display:flex;align-items:center;justify-content:center;border-radius:9px;background:#eaf3fc;font-size:18px}`n"
        . ".state{margin:10px 0 0 47px;color:#16815c;font-size:13px;font-weight:600}`n"
        . ".state.offline{color:#b45353}`n"
        . ".section{margin-top:22px}`n"
        . ".section-title{font-size:18px;font-weight:700;margin:0 0 12px}`n"
        . ".sites{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}`n"
        . ".site-item{display:flex;align-items:center;gap:12px;text-decoration:none;color:#26384c;background:#fff;border:1px solid #e4eaf1;padding:13px 15px;border-radius:10px;transition:.12s}`n"
        . ".site-item:hover{border-color:#4b91c9;background:#f8fbff}`n"
        . ".site-icon{font-size:18px}`n"
        . ".site-arrow{margin-left:auto;color:#3982bd}`n"
        . ".empty{color:#64748b;font-size:14px;background:#fff;border:1px solid #e4eaf1;border-radius:10px;padding:16px;margin:0}`n"
        . ".quick{display:flex;gap:10px;flex-wrap:wrap;align-items:center;margin-top:18px}`n"
        . ".quick a,.quick button{display:inline-block;padding:10px 16px;background:#1769aa;color:#fff;border:none;border-radius:8px;text-decoration:none;font-size:13px;font-weight:600;cursor:pointer;font-family:inherit}`n"
        . ".quick a:hover,.quick button:hover{background:#105486}`n"
        . ".quick .sync-btn{background:#156d53}`n"
        . ".quick .sync-btn:hover{background:#0f543f}`n"
        . ".sync-msg{font-size:13px;color:#156d53;font-weight:600}`n"
        . "footer{text-align:center;color:#8492a5;font-size:12px;padding:24px 15px}`n"
        . "@media(max-width:700px){h1{font-size:22px}.grid{grid-template-columns:1fr}.sites{grid-template-columns:1fr}.top{padding:22px 16px}}`n"
        . "</style>`n"
        . "</head>`n"
        . "<body>`n"
        . "<header class='top'><div class='wrap'>`n"
        . "<div class='brand'>`n"
        . "<div><div class='brand-name'>▣ UAServer Free</div>"
        . "<div class='version'>" AppBuildTag startupLabel "</div></div>`n"
        . "<div class='badge-group'>"
        . "<div id='speed-meter' class='speed-pill'>" speedLabel " —</div>"
        . "<div class='badge " statusClass "'>" serverLabel "</div>"
        . "</div>`n"
        . "</div>`n"
        . "<h1>" headerTitle "</h1>`n"
        . "<p class='subtitle'>" headerSubtitle "</p>`n"
        . "</div></header>`n"
        . "<main class='main'>`n"
        . "<div class='grid'>`n"
        . "<div class='card'><div class='card-head'><span class='ico'>🌐</span>Nginx</div>"
        . "<div class='state " (ServerStarted ? "" : "offline") "'>" nginxStatus "</div></div>`n"
        . "<div class='card'><div class='card-head'><span class='ico'>⚙️</span>" phpStatus "</div>"
        . "<div class='state " (ServerStarted ? "" : "offline") "'>" (ServerStarted ? L("3 FastCGI workers + OPcache", "3 FastCGI workers + OPcache") : L("Зупинено", "Stopped")) "</div></div>`n"
        . "<div class='card'><div class='card-head'><span class='ico'>🗄️</span>MariaDB</div>"
        . "<div class='state " (ServerStarted ? "" : "offline") "'>" mysqlStatus "</div></div>`n"
        . "</div>`n"
        . "<div class='quick'>`n"
        . "<a href='/phpmyadmin/'>🗄 phpMyAdmin</a>`n"
        . "<a href='http://localhost" portSuffix "/'>⌂ " L("Головна", "Home") "</a>`n"
        . "<button type='button' class='sync-btn' onclick='openSync()'>" syncBtnLabel "</button>`n"
        . "<span id='sync-msg' class='sync-msg'></span>`n"
        . "</div>`n"
        . "<section class='section'><h2 class='section-title'>" sitesTitle "</h2>`n"
        . "<div class='sites'>" siteHtml "</div></section>`n"
        . "</main>`n"
        . "<footer>UAServer Free " AppVersion " · 127.0.0.1:" MysqlPort " (root, " L("без пароля", "no password") ")</footer>`n"
        . "<script>"
        . "function openSync(){fetch('/_uaserver-home/sync-trigger.php',{method:'POST'}).then(()=>{document.getElementById('sync-msg').textContent='" syncNotice "';}).catch(()=>{});}"
        . "window.addEventListener('load',function(){setTimeout(function(){var nav=performance.getEntriesByType('navigation')[0];if(nav){var ttfb=Math.max(1,Math.round(nav.responseStart-nav.requestStart));var load=Math.max(1,Math.round(nav.domContentLoadedEventEnd-nav.startTime));document.getElementById('speed-meter').textContent='" speedLabel " '+ttfb+' мс (DOM '+load+' мс)';}},20);});"
        . "</script>`n"
        . "</body></html>"

    WriteTextFile(pagePath, html)
}

; ============================================================
; ЯРЛИК НА РОБОЧИЙ СТІЛ
; ============================================================

IsRemovableDrive() {
    global BaseDir, IsRemovableCached
    if IsRemovableCached != -1
        return IsRemovableCached = 1
    drive := SubStr(BaseDir, 1, 2)
    try {
        res := DriveGetType(drive) = "Removable"
        IsRemovableCached := res ? 1 : 0
        return res
    } catch {
        IsRemovableCached := 0
        return false
    }
}

CreateDesktopShortcut(force := false) {
    global BaseDir

    if !force {
        if IsRemovableDrive()
            return
        if IniRead(BaseDir "\settings.ini", "General", "ShortcutCreated", "0") = "1"
            return
    }

    shortcutPath := A_Desktop "\UAServer.lnk"
    iconPath := BaseDir "\logo.ico"

    try {
        if A_IsCompiled {
            targetPath := A_ScriptFullPath
            targetArgs := ""

            if !FileExist(iconPath)
                iconPath := A_ScriptFullPath
        } else {
            targetPath := A_AhkPath
            targetArgs := '"' A_ScriptFullPath '"'

            if !FileExist(iconPath)
                iconPath := A_AhkPath
        }

        if FileExist(shortcutPath)
            FileDelete(shortcutPath)

        FileCreateShortcut(
            targetPath,
            shortcutPath,
            BaseDir,
            targetArgs,
            "Запуск UAServer Free",
            iconPath
        )

        IniWrite("1", BaseDir "\settings.ini", "General", "ShortcutCreated")

        if force {
            TrayTip(
                L("Ярлик UAServer створено на робочому столі.", "Desktop shortcut created."),
                "UAServer Free",
                1
            )
        }
    } catch {
    }
}

; ============================================================
; СИНХРОНІЗАЦІЯ МІЖ ЛОКАЛЬНИМИ СЕРВЕРАМИ (ФЛЕШКА <-> ПК)
; ============================================================

ShowSyncWindow(*) {
    global SyncGuiRef, BaseDir, SyncQueue, SyncIsRunning

    if IsObject(SyncGuiRef) {
        try {
            SyncGuiRef.Show()
            WinActivate(SyncGuiRef.Hwnd)
            return
        } catch {
            SyncGuiRef := 0
        }
    }

    savedTarget := IniRead(BaseDir "\settings.ini", "Sync", "TargetDir", "")
    if savedTarget = "" && DirExist("D:\UAServer") && NormalizeComparePath("D:\UAServer") != NormalizeComparePath(BaseDir)
        savedTarget := "D:\UAServer"

    syncGui := Gui("+Resize +MinSize660x480", L("Синхронізація UAServer", "UAServer Sync"))
    SyncGuiRef := syncGui
    syncGui.SetFont("s10", "Segoe UI")

    syncGui.AddText("w640", L("Поточний сервер: ", "Current server: ") . BaseDir)
    syncGui.AddText("xm y+10 w640", L("Шлях до другого сервера (наприклад D:\UAServer):", "Path to second server (e.g. D:\UAServer):"))

    targetEdit := syncGui.AddEdit("xm y+4 w530", savedTarget)
    browseBtn := syncGui.AddButton("x+8 yp-1 w100", L("Огляд...", "Browse..."))

    syncGui.AddText("xm y+12 w640", L("Напрямок:", "Direction:"))
    dirPush := syncGui.AddRadio("xm y+4 Checked", L("Поточний сервер  →  Другий сервер (перенести зміни на ПК)", "Current server  →  Second server"))
    dirPull := syncGui.AddRadio("xm y+4", L("Другий сервер  →  Поточний сервер (забрати зміни сюди)", "Second server  →  Current server"))

    chkWww := syncGui.AddCheckbox("xm y+12 Checked", L("Сайти (www — лише нові та змінені файли)", "Websites (www — new and modified files only)"))
    chkDb := syncGui.AddCheckbox("xm y+4 Checked", L("Бази даних (bin\mysql\data — із безпечною зупинкою MariaDB)", "Databases (bin\mysql\data — with safe MariaDB stop)"))

    analyzeBtn := syncGui.AddButton("xm y+14 w160 h32", L("🔍 Аналізувати", "🔍 Analyze"))
    syncBtn := syncGui.AddButton("x+10 yp w180 h32 Disabled", L("▶ Синхронізувати", "▶ Synchronize"))
    closeBtn := syncGui.AddButton("x+10 yp w110 h32", L("Закрити", "Close"))

    statusLbl := syncGui.AddText("xm y+12 w640", L("Вкажіть папку другого сервера та натисніть «Аналізувати».", "Select the target server folder and click Analyze."))
    progBar := syncGui.AddProgress("xm y+6 w640 h16 Range0-100", 0)

    lv := syncGui.AddListView("xm y+10 w640 r11 Grid", [
        L("Стан", "Status"),
        L("Розділ", "Area"),
        L("Файл", "File"),
        L("Розмір", "Size")
    ])
    lv.ModifyCol(1, 95)
    lv.ModifyCol(2, 85)
    lv.ModifyCol(3, 355)
    lv.ModifyCol(4, 90)

    browseBtn.OnEvent("Click", (*) => BrowseSyncTarget(targetEdit))
    analyzeBtn.OnEvent("Click", (*) => RunSyncAnalyze(targetEdit, dirPush, chkWww, chkDb, lv, statusLbl, syncBtn, progBar))
    syncBtn.OnEvent("Click", (*) => RunSyncExecute(targetEdit, dirPush, chkWww, chkDb, lv, statusLbl, syncBtn, analyzeBtn, progBar))
    closeBtn.OnEvent("Click", (*) => CloseSyncWindow())
    syncGui.OnEvent("Close", (*) => CloseSyncWindow())

    syncGui.Show("AutoSize Center")
}

CloseSyncWindow() {
    global SyncGuiRef, SyncIsRunning
    if SyncIsRunning
        return
    if IsObject(SyncGuiRef) {
        try SyncGuiRef.Destroy()
        SyncGuiRef := 0
    }
}

BrowseSyncTarget(targetEdit) {
    selected := DirSelect(targetEdit.Value, 1, L("Оберіть кореневу папку другого UAServer", "Select root folder of second UAServer"))
    if selected != ""
        targetEdit.Value := RTrim(selected, "\/")
}

FormatBytesHuman(bytes) {
    if bytes < 1024
        return bytes " B"
    if bytes < 1048576
        return Round(bytes / 1024, 1) " KB"
    return Round(bytes / 1048576, 2) " MB"
}

ShouldSyncFile(srcFile, dstFile) {
    if !FileExist(dstFile)
        return "new"

    srcSize := FileGetSize(srcFile)
    dstSize := FileGetSize(dstFile)
    if srcSize != dstSize
        return "changed"

    srcTime := FileGetTime(srcFile, "M")
    dstTime := FileGetTime(dstFile, "M")
    if DateDiff(srcTime, dstTime, "Seconds") > 2
        return "changed"

    return ""
}

ValidateSyncFolders(targetDir, pushMode) {
    global BaseDir

    other := RTrim(Trim(targetDir), "\/")
    if other = "" {
        MsgBox(L("Вкажіть папку другого сервера.", "Please specify the second server folder."), "UAServer", "Icon!")
        return false
    }
    if NormalizeComparePath(other) = NormalizeComparePath(BaseDir) {
        MsgBox(L("Неможливо синхронізувати сервер сам із собою.", "Cannot sync a server with itself."), "UAServer", "Icon!")
        return false
    }
    if !DirExist(other) {
        MsgBox(L("Папка другого сервера не існує:`n", "Target folder does not exist:`n") . other, "UAServer", "Iconx")
        return false
    }
    if !FileExist(other "\UAServer.exe") && !DirExist(other "\bin") && !DirExist(other "\www") {
        ans := MsgBox(
            L(
                "У вибраній папці не знайдено UAServer.exe або bin\:`n" other "`n`nПродовжити аналіз?",
                "UAServer.exe or bin\ not found in:`n" other "`n`nContinue anyway?"
            ),
            "UAServer",
            "YesNo Icon!"
        )
        if ans != "Yes"
            return false
    }

    SafeIniWrite(other, BaseDir "\settings.ini", "Sync", "TargetDir")
    return {
        src: pushMode ? BaseDir : other,
        dst: pushMode ? other : BaseDir
    }
}

ScanFolderDiff(srcRoot, dstRoot, areaLabel, skipRootFolders, skipFileExts, queue, &skippedCount) {
    if !DirExist(srcRoot)
        return

    srcRootLen := StrLen(srcRoot)

    loop files srcRoot "\*", "FR" {
        fullPath := A_LoopFileFullPath
        relPath := SubStr(fullPath, srcRootLen + 2)

        topSegment := relPath
        slashPos := InStr(relPath, "\")
        if slashPos
            topSegment := SubStr(relPath, 1, slashPos - 1)

        if skipRootFolders.Has(StrLower(topSegment))
            continue

        SplitPath(fullPath, &fileName, , &ext)
        if skipFileExts.Has(StrLower(ext)) || StrLower(fileName) = "my.ini"
            continue

        dstPath := dstRoot "\" relPath
        state := ShouldSyncFile(fullPath, dstPath)
        if state != "" {
            queue.Push({
                state: state,
                area: areaLabel,
                rel: relPath,
                src: fullPath,
                dst: dstPath,
                size: A_LoopFileSize
            })
        } else {
            skippedCount++
        }
    }
}

RunSyncAnalyze(targetEdit, dirPush, chkWww, chkDb, lv, statusLbl, syncBtn, progBar) {
    global SyncQueue, SyncIsRunning

    if SyncIsRunning
        return

    dirs := ValidateSyncFolders(targetEdit.Value, dirPush.Value)
    if !IsObject(dirs)
        return

    if !chkWww.Value && !chkDb.Value {
        MsgBox(L("Оберіть хоча б один розділ для синхронізації (www або бази даних).", "Select at least one area to sync."), "UAServer", "Icon!")
        return
    }

    SyncQueue := []
    skippedCount := 0
    lv.Delete()
    syncBtn.Enabled := false
    progBar.Value := 15
    statusLbl.Value := L("Аналіз файлів...", "Analyzing files...")

    skipWww := Map("_uaserver-home", true, "tmp", true)
    skipWwwExt := Map()

    if chkWww.Value
        ScanFolderDiff(dirs.src "\www", dirs.dst "\www", "www", skipWww, skipWwwExt, SyncQueue, &skippedCount)

    progBar.Value := 55

    skipDb := Map()
    skipDbExt := Map("pid", true, "err", true, "tmp", true)
    if chkDb.Value
        ScanFolderDiff(dirs.src "\bin\mysql\data", dirs.dst "\bin\mysql\data", "MariaDB", skipDb, skipDbExt, SyncQueue, &skippedCount)

    progBar.Value := 90

    newCnt := 0
    chgCnt := 0
    totalBytes := 0
    previewLimit := 500

    for idx, item in SyncQueue {
        if item.state = "new"
            newCnt++
        else
            chgCnt++
        totalBytes += item.size

        if idx <= previewLimit {
            stateLabel := item.state = "new" ? L("Новий", "New") : L("Змінено", "Modified")
            lv.Add("", stateLabel, item.area, item.rel, FormatBytesHuman(item.size))
        }
    }

    progBar.Value := 100

    if SyncQueue.Length = 0 {
        statusLbl.Value := L(
            "Усе вже синхронізовано! Без змін: " skippedCount " файлів.",
            "Everything is already in sync! Unchanged: " skippedCount " files."
        )
        return
    }

    extraNote := SyncQueue.Length > previewLimit
        ? L(" (у списку показані перші " previewLimit ")", " (showing first " previewLimit ")")
        : ""

    statusLbl.Value := L(
        "Нових: " newCnt " · Змінених: " chgCnt " · Без змін: " skippedCount " · До копіювання: " FormatBytesHuman(totalBytes) . extraNote,
        "New: " newCnt " · Modified: " chgCnt " · Unchanged: " skippedCount " · To copy: " FormatBytesHuman(totalBytes) . extraNote
    )
    syncBtn.Enabled := true
}

RunSyncExecute(targetEdit, dirPush, chkWww, chkDb, lv, statusLbl, syncBtn, analyzeBtn, progBar) {
    global SyncQueue, SyncIsRunning, BaseDir, ServerStarted

    if SyncIsRunning || SyncQueue.Length = 0
        return

    dirs := ValidateSyncFolders(targetEdit.Value, dirPush.Value)
    if !IsObject(dirs)
        return

    hasDbItems := false
    for item in SyncQueue {
        if item.area = "MariaDB" {
            hasDbItems := true
            break
        }
    }

    otherDir := dirPush.Value ? dirs.dst : dirs.src
    if hasDbItems {
        otherMysql := FindProcessesByDir(["mysqld.exe", "mariadbd.exe"], otherDir "\bin\mysql")
        if otherMysql.Length > 0 {
            MsgBox(
                L(
                    "На другому сервері зараз запущена MariaDB (" otherDir ").`n"
                    . "Зупиніть інший UAServer перед синхронізацією баз даних, щоб не пошкодити таблиці.",
                    "MariaDB is currently running in the target server (" otherDir ").`n"
                    . "Stop the other UAServer before syncing databases."
                ),
                "UAServer",
                "Iconx"
            )
            return
        }
    }

    SyncIsRunning := true
    syncBtn.Enabled := false
    analyzeBtn.Enabled := false
    wasServerRunning := ServerStarted

    try {
        if hasDbItems && ServerStarted {
            statusLbl.Value := L("Зупинка локальної MariaDB перед копіюванням баз...", "Stopping local MariaDB before copying databases...")
            if !StopServer()
                throw Error(L("Не вдалося зупинити локальну MariaDB.", "Could not stop local MariaDB."))
        }

        total := SyncQueue.Length
        copied := 0
        failed := 0

        for idx, item in SyncQueue {
            SplitPath(item.dst, , &dstParent)
            if dstParent != "" && !DirExist(dstParent)
                DirCreate(dstParent)

            try {
                FileCopy(item.src, item.dst, true)
                copied++
            } catch {
                failed++
            }

            if Mod(idx, 10) = 0 || idx = total {
                pct := Round((idx * 100) / total)
                progBar.Value := pct
                statusLbl.Value := L(
                    "Копіювання: " idx " / " total " (" item.rel ")",
                    "Copying: " idx " / " total " (" item.rel ")"
                )
            }
        }

        if hasDbItems && wasServerRunning {
            statusLbl.Value := L("Повторний запуск сервера...", "Restarting server...")
            StartServer()
        }

        SyncQueue := []
        progBar.Value := 100
        statusLbl.Value := L(
            "Синхронізацію завершено! Скопійовано: " copied (failed > 0 ? ", помилок: " failed : ""),
            "Sync completed! Copied: " copied (failed > 0 ? ", errors: " failed : "")
        )
        TrayTip(L("Синхронізацію завершено (" copied " файлів).", "Sync complete (" copied " files)."), "UAServer Free", 1)

    } catch as err {
        statusLbl.Value := L("Помилка синхронізації: ", "Sync error: ") . err.Message
        MsgBox(err.Message, "UAServer", "Iconx")
    } finally {
        SyncIsRunning := false
        analyzeBtn.Enabled := true
    }
}

; ============================================================
; КЕРУВАННЯ PHP-CGI WORKERS ТА ТРИГЕРОМ СИНХРОНІЗАЦІЇ
; ============================================================

AssignProcessToKillJob(pid) {
    global WorkerJobHandle
    if !pid
        return
    if !WorkerJobHandle {
        WorkerJobHandle := DllCall("CreateJobObjectW", "ptr", 0, "ptr", 0, "ptr")
        if WorkerJobHandle {
            infoSize := (A_PtrSize = 8) ? 144 : 112
            info := Buffer(infoSize, 0)
            NumPut("uint", 0x2000, info, 16) ; JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            if !DllCall("SetInformationJobObject", "ptr", WorkerJobHandle, "int", 9, "ptr", info, "uint", infoSize, "int") {
                DllCall("CloseHandle", "ptr", WorkerJobHandle)
                WorkerJobHandle := 0
            }
        }
    }
    if WorkerJobHandle {
        hProc := DllCall("OpenProcess", "uint", 0x0101, "int", 0, "uint", pid, "ptr") ; PROCESS_SET_QUOTA | PROCESS_TERMINATE
        if hProc {
            DllCall("AssignProcessToJobObject", "ptr", WorkerJobHandle, "ptr", hProc, "int")
            DllCall("CloseHandle", "ptr", hProc)
        }
    }
}

PushUniquePid(arr, pid) {
    if !pid || pid <= 0
        return
    for existing in arr {
        if existing = pid
            return
    }
    arr.Push(pid)
}

ForceKillPidTree(pid) {
    if !pid || !ProcessExist(pid)
        return
    try ProcessClose(pid)
    if ProcessExist(pid) {
        try RunWait('taskkill.exe /F /T /PID ' pid, , "Hide")
    }
}

StartPhpWorkerOnPort(port) {
    global PhpExe, PhpIni, PhpDir, SyncTriggerFile

    EnvSet("PHP_FCGI_MAX_REQUESTS", "10000")
    EnvSet("PHP_FCGI_CHILDREN", "0")
    EnvSet("UASERVER_SYNC_TRIGGER", SyncTriggerFile)
    phpCommand := '"' PhpExe '" -b 127.0.0.1:' port ' -c "' PhpIni '"'
    pid := 0
    Run(phpCommand, PhpDir, "Hide", &pid)
    AssignProcessToKillJob(pid)
    return pid
}

WatchProcesses(*) {
    global ServerStarted, IsStopping, PhpWorkers, SyncTriggerFile

    if FileExist(SyncTriggerFile) {
        try FileDelete(SyncTriggerFile)
        ShowSyncWindow()
    }

    if !ServerStarted || IsStopping
        return

    for index, worker in PhpWorkers {
        if !worker.pid || !ProcessExist(worker.pid) {
            newPid := StartPhpWorkerOnPort(worker.port)
            if newPid
                PhpWorkers[index].pid := newPid
        }
    }
}

; ============================================================
; ЗАПУСК СЕРВЕРА (МИТТЄВИЙ СТАРТ ІЗ КЕШУВАННЯМ КОНФІГІВ)
; ============================================================

ResolveRuntimePorts() {
    global DefaultHttpPort, DefaultPhpPort, DefaultMysqlPort
    global CurPort, PhpPort, MysqlPort, PhpWorkerCount, PhpWorkers

    used := Map()

    if IsTcpPortFree(DefaultHttpPort) {
        CurPort := DefaultHttpPort
    } else {
        CurPort := FindFreePort(8080, 50, used)
        if !CurPort
            throw Error(L("Не знайдено вільного HTTP-порту (80, 8080+).", "No free HTTP port found (80, 8080+)."))
    }
    used[CurPort] := true

    PhpWorkers := []
    nextPhpPort := DefaultPhpPort
    loop PhpWorkerCount {
        freePhp := FindFreePort(nextPhpPort, 50, used)
        if !freePhp
            throw Error(L("Не знайдено вільного порту для PHP FastCGI.", "No free port found for PHP FastCGI."))
        used[freePhp] := true
        PhpWorkers.Push({port: freePhp, pid: 0})
        nextPhpPort := freePhp + 1
    }
    PhpPort := PhpWorkers[1].port

    if IsTcpPortFree(DefaultMysqlPort) {
        MysqlPort := DefaultMysqlPort
    } else {
        freeMysql := FindFreePort(3307, 30, used)
        if !freeMysql
            throw Error(L("Порт MariaDB 3306 зайнятий, і вільних портів 3307+ не знайдено.", "MariaDB port 3306 is busy and no free ports 3307+ were found."))
        MysqlPort := freeMysql
    }
}

RunNginxTestWithDiagnostics(nginxArgs) {
    global NginxExe, NginxDir, LogsDir

    testResult := RunWait('"' NginxExe '" ' nginxArgs ' -t', NginxDir, "Hide")
    if testResult = 0
        return

    nginxTestLog := LogsDir "\nginx_test.log"
    if FileExist(nginxTestLog)
        try FileDelete(nginxTestLog)

    psNginxArgs := StrReplace(nginxArgs, '"', "'")
    psCmd := "& '" StrReplace(NginxExe, "'", "''") "' " psNginxArgs " -t *>&1 | Out-File -FilePath '" StrReplace(nginxTestLog, "'", "''") "' -Encoding utf8"
    try RunWait('powershell.exe -NoLogo -NoProfile -Command "' psCmd '"', NginxDir, "Hide")

    testDetails := ""
    if FileExist(nginxTestLog) {
        try testDetails := Trim(FileRead(nginxTestLog, "UTF-8"))
    }
    if testDetails = ""
        testDetails := ReadLastLogLine(LogsDir "\nginx_error.log")

    throw Error(
        L("Nginx не пройшов перевірку конфігурації. Код: ", "Nginx configuration test failed. Exit code: ") . testResult
        . (testDetails != "" ? "`n`n" testDetails : "")
    )
}

SetFastBootTrayMenu() {
    tray := A_TrayMenu
    tray.Delete()
    tray.Add(L("⏳ Запуск сервера...", "⏳ Starting server..."), (*) => 0)
    tray.Add(L("🔁 Синхронізувати сервери...", "🔁 Sync servers..."), ShowSyncWindow)
    tray.Add()
    tray.Add(L("❌ Вийти", "❌ Exit"), ExitUAServer)
}

HasRunningLocalProcesses() {
    global NginxPID, MysqlPID, PhpWorkers, NginxDir, BaseDir
    if (NginxPID && ProcessExist(NginxPID)) || (MysqlPID && ProcessExist(MysqlPID))
        return true
    for w in PhpWorkers {
        if w.pid && ProcessExist(w.pid)
            return true
    }
    nginxPidFile := NginxDir "\logs\nginx.pid"
    if FileExist(nginxPidFile) {
        try {
            p := Trim(FileRead(nginxPidFile, "UTF-8"))
            if RegExMatch(p, "^\d+$") && ProcessExist(Integer(p))
                return true
        } catch {
        }
    }
    if FindProcessesByDir(["nginx.exe", "php-cgi.exe", "mysqld.exe", "mariadbd.exe"], BaseDir "\bin").Length > 0
        return true
    if FindLocalMysqlPID()
        return true
    return false
}

StartServer(openStartPage := false) {
    global NginxExe, PhpExe, MysqlExe
    global NginxDir, PhpDir, MysqlDir, PhpMyAdminDir
    global NginxConf, PhpIni, MysqlIni, CaCertFile
    global NginxPID, PhpWorkers, MysqlPID
    global ServerStarted, BaseDir, LogsDir, CurPHP, WorkTmpDir
    global CurPort, MysqlPort, DefaultHttpPort, DefaultPhpPort, DefaultMysqlPort

    bootBegin := A_TickCount
    UpdatePaths()

    if ServerStarted || HasRunningLocalProcesses() {
        if !StopServer() {
            try UpdateMenu()
            return
        }
    }

    missing := ""
    if !FileExist(NginxExe)
        missing .= "`n- " NginxExe
    if !FileExist(PhpExe)
        missing .= "`n- " PhpExe
    if !FileExist(MysqlExe)
        missing .= "`n- " MysqlExe
    if !FileExist(PhpMyAdminDir "\index.php")
        missing .= "`n- " PhpMyAdminDir

    if missing != "" {
        try UpdateMenu()
        MsgBox(
            L("Не знайдено необхідні файли або папки:`n", "Required files or folders not found:`n")
            . missing . "`n`n"
            . L("Перевір структуру папок UAServer.", "Check the UAServer folder structure."),
            "UAServer",
            "Iconx"
        )
        return
    }

    try {
        ResolveRuntimePorts()

        settingsFile := BaseDir "\settings.ini"
        hasIpv6 := IsIpv6Available()

        workersSig := ""
        for w in PhpWorkers
            workersSig .= (workersSig != "" ? "," : "") . w.port

        currentSig := "v8512|" BaseDir "|" WorkTmpDir "|" CurPHP "|" CurPort "|" MysqlPort "|" workersSig "|" (FileExist(CaCertFile) ? "1" : "0") "|" (hasIpv6 ? "1" : "0")
        savedSig := IniRead(settingsFile, "Cache", "ConfigSig", "")

        configsReady := (savedSig = currentSig)
            && FileExist(PhpIni)
            && FileExist(MysqlIni)
            && FileExist(NginxConf)
            && DirExist(MysqlDir "\data\mysql")
            && DirExist(WorkTmpDir "\session")
            && DirExist(WorkTmpDir "\opcache")
            && DirExist(LogsDir)

        if !configsReady
            CreateDirs()

        CleanupStaleTempFiles()
        staleNginxPid := NginxDir "\logs\nginx.pid"
        if FileExist(staleNginxPid)
            try FileDelete(staleNginxPid)

        nginxArgs := GetNginxCliArgs()

        if !configsReady {
            WriteStartupLog("=== Regenerating configs. BaseDir=" BaseDir " WorkTmp=" WorkTmpDir " ===")
            WritePhpConfig()
            WriteMysqlConfig()
            EnsureMysqlData()
            EnsurePhpMyAdminConfig()
            WriteNginxConfig(hasIpv6)
        }

        ; Переконуємося, що стартова сторінка існує до запуску Nginx
        if !FileExist(HomeDir "\index.html") || !FileExist(HomeDir "\sync-trigger.php") {
            try BuildStartPage(false, 0)
        }

        ; Запам'ятовуємо розміри логів ДО запуску, щоб не показувати старі помилки
        nginxLogPath := LogsDir "\nginx_error.log"
        phpLogPath := LogsDir "\php_error.log"
        mysqlLogPath := LogsDir "\mysql_error.log"
        nginxLogOffset := GetLogFileSize(nginxLogPath)
        phpLogOffset := GetLogFileSize(phpLogPath)
        mysqlLogOffset := GetLogFileSize(mysqlLogPath)

        ; Запускаємо MariaDB, PHP пул і Nginx паралельно
        mysqlIniArg := PortableWinPath(MysqlIni)
        Run('"' MysqlExe '" --defaults-file="' mysqlIniArg '"', MysqlDir, "Hide", &MysqlPID)

        for index, worker in PhpWorkers {
            pid := StartPhpWorkerOnPort(worker.port)
            PhpWorkers[index].pid := pid
        }

        Run('"' NginxExe '" ' nginxArgs, NginxDir, "Hide", &NginxPID)
        AssignProcessToKillJob(NginxPID)

        ; Неблокуюче очікування готовності Nginx (на USB до 12 с, на ПК до 5 с)
        nginxTimeout := IsRemovableDrive() ? 12000 : 5000
        waitStart := A_TickCount
        nginxReady := false
        while (A_TickCount - waitStart < nginxTimeout) {
            if IsTcpPortListening(CurPort, 60) {
                nginxReady := true
                break
            }
            if NginxPID && !ProcessExist(NginxPID) {
                ; Дамо 150 мс на випадок, якщо master перевідкріпився
                Sleep(150)
                if IsTcpPortListening(CurPort, 60)
                    nginxReady := true
                break
            }
            Sleep(25)
        }

        if !nginxReady {
            try RunNginxTestWithDiagnostics(nginxArgs)
            catch as testErr {
                throw testErr
            }
            nginxErr := ReadLogSinceOffset(nginxLogPath, nginxLogOffset)
            throw Error(
                L("Nginx не запустився.", "Nginx failed to start.")
                . (nginxErr != "" ? "`n" nginxErr : "")
                . "`n" L("Перевір logs/nginx_error.log.", "Check logs/nginx_error.log.")
            )
        }

        activeWorkers := 0
        for worker in PhpWorkers {
            if worker.pid && ProcessExist(worker.pid)
                activeWorkers++
        }
        if activeWorkers = 0 {
            phpErr := ReadLogSinceOffset(phpLogPath, phpLogOffset)
            throw Error(
                L("PHP FastCGI не запустився.", "PHP FastCGI failed to start.")
                . (phpErr != "" ? "`n" phpErr : "")
                . "`n" L("Перевір logs/php_error.log.", "Check logs/php_error.log.")
            )
        }

        mysqlTimeout := IsRemovableDrive() ? 30000 : 15000
        if !WaitForMysqlReady(mysqlTimeout, MysqlPID) {
            lastMysqlErr := ReadLogSinceOffset(mysqlLogPath, mysqlLogOffset)
            if lastMysqlErr = ""
                lastMysqlErr := ReadLastLogLine(mysqlLogPath)
            WriteStartupLog("MariaDB startup failed. Last error: " lastMysqlErr)

            throw Error(
                L("MariaDB не вдалося запустити або вона не відповідає.", "MariaDB failed to start or is not responding.")
                . (lastMysqlErr != "" ? "`n`n" lastMysqlErr : "")
                . "`n`n" L("Перевір журнал: ", "Check log: ") . mysqlLogPath
            )
        }

        if !configsReady
            SafeIniWrite(currentSig, settingsFile, "Cache", "ConfigSig")

        actualMysqlPID := FindLocalMysqlPID()
        if actualMysqlPID
            MysqlPID := actualMysqlPID

        ServerStarted := true
        SetTimer(WatchProcesses, 1000)

    } catch as err {
        ServerStarted := false
        errDetails := FormatStartupError(err)
        WriteStartupLog("STARTUP ERROR: " errDetails)

        StopServer()
        try UpdateMenu()

        MsgBox(
            L("Помилка запуску:`n", "Startup error:`n") . errDetails,
            "UAServer",
            "Iconx"
        )
        return
    }

    ; Некритичні кроки після запуску: помилка інтерфейсу або браузера НЕ має зупиняти сервер
    try BuildStartPage(false, A_TickCount - bootBegin)
    catch as uiErr {
        WriteStartupLog("WARN BuildStartPage: " FormatStartupError(uiErr))
    }

    try UpdateMenu()
    catch as uiErr {
        WriteStartupLog("WARN UpdateMenu: " FormatStartupError(uiErr))
    }

    if openStartPage {
        portSuffix := CurPort = 80 ? "" : ":" CurPort
        try Run("http://localhost" portSuffix "/")
        catch as uiErr {
            WriteStartupLog("WARN OpenBrowser: " FormatStartupError(uiErr))
        }
    }

    notice := L("Локальний сервер запущено за " (A_TickCount - bootBegin) " мс.", "Local server started in " (A_TickCount - bootBegin) " ms.")
    if CurPort != DefaultHttpPort || MysqlPort != DefaultMysqlPort {
        notice .= "`n" L(
            "Порти адаптовано: HTTP=" CurPort ", MariaDB=" MysqlPort,
            "Adapted ports: HTTP=" CurPort ", MariaDB=" MysqlPort
        )
    }
    try TrayTip(notice, "UAServer Free", 1)
}

; ============================================================
; ШВИДКА ПАРАЛЕЛЬНА ЗУПИНКА СЕРВЕРА (БЕЗ ЗАВИСАНЬ НА ВИХОДІ)
; ============================================================

ReadMysqlIniPort() {
    global MysqlIni
    if !FileExist(MysqlIni)
        return 0
    try {
        raw := Trim(IniRead(MysqlIni, "mysqld", "port", ""))
        if RegExMatch(raw, "^\d+$") {
            p := Integer(raw)
            if p >= 1 && p <= 65535
                return p
        }
    } catch {
    }
    return 0
}

SendMysqlShutdown(ports) {
    global MysqlAdminExe, MysqlDir
    if !FileExist(MysqlAdminExe)
        return false

    sent := false
    for port in ports {
        if IsTcpPortListening(port, 100) {
            mysqlStopCommand := '"' MysqlAdminExe '" --no-defaults --protocol=tcp --connect-timeout=5'
                . ' -u root -h 127.0.0.1 -P ' port
                . ' shutdown'
            try {
                Run(mysqlStopCommand, MysqlDir, "Hide")
                sent := true
            }
        }
    }
    return sent
}

StopServer(*) {
    global NginxExe, NginxDir, NginxConf, BaseDir
    global MysqlAdminExe, MysqlDir, MysqlPort, MysqlPidFile, LogsDir
    global NginxPID, PhpWorkers, MysqlPID
    global ServerStarted, IsStopping

    if IsStopping
        return true

    IsStopping := true
    SetTimer(WatchProcesses, 0)
    stopFailed := false

    try {
        binDir := BaseDir "\bin"

        ; 1. ОДНИМ знімком Win32 API збираємо ВСІ процеси саме цього UAServer (nginx, php85, php74, mysql)
        nginxPids := []
        phpPids := []
        mysqlPids := []

        if NginxPID && ProcessExist(NginxPID)
            PushUniquePid(nginxPids, NginxPID)
        nginxPidFile := NginxDir "\logs\nginx.pid"
        if FileExist(nginxPidFile) {
            try {
                p := Trim(FileRead(nginxPidFile, "UTF-8"))
                if RegExMatch(p, "^\d+$") && ProcessExist(Integer(p))
                    PushUniquePid(nginxPids, Integer(p))
            } catch {
            }
        }

        for worker in PhpWorkers {
            if worker.pid && ProcessExist(worker.pid)
                PushUniquePid(phpPids, worker.pid)
        }
        PhpWorkers := []

        if MysqlPID && ProcessExist(MysqlPID)
            PushUniquePid(mysqlPids, MysqlPID)
        if FileExist(MysqlPidFile) {
            try {
                p := Trim(FileRead(MysqlPidFile, "UTF-8"))
                if RegExMatch(p, "^\d+$") && ProcessExist(Integer(p))
                    PushUniquePid(mysqlPids, Integer(p))
            } catch {
            }
        }

        for proc in FindProcessesByDir(["nginx.exe", "php-cgi.exe", "mysqld.exe", "mariadbd.exe"], binDir) {
            lname := StrLower(proc.name)
            if lname = "nginx.exe"
                PushUniquePid(nginxPids, proc.pid)
            else if lname = "php-cgi.exe"
                PushUniquePid(phpPids, proc.pid)
            else
                PushUniquePid(mysqlPids, proc.pid)
        }

        mysqlCandidatePorts := []
        iniMysqlPort := ReadMysqlIniPort()
        if iniMysqlPort > 0
            mysqlCandidatePorts.Push(iniMysqlPort)
        if MysqlPort > 0 && MysqlPort != iniMysqlPort
            mysqlCandidatePorts.Push(MysqlPort)

        ; 2. ПАРАЛЕЛЬНО: швидкий nginx -s stop, штатний shutdown MariaDB і негайне закриття ВСІХ php-cgi.exe
        if nginxPids.Length > 0 && FileExist(NginxExe) && FileExist(NginxConf) {
            try Run('"' NginxExe '" ' GetNginxCliArgs() ' -s stop', NginxDir, "Hide")
        }

        mysqlShutdownSent := false
        if mysqlPids.Length > 0 {
            if !FileExist(MysqlAdminExe) {
                stopFailed := true
            } else {
                mysqlShutdownSent := SendMysqlShutdown(mysqlCandidatePorts)
            }
        }

        for pp in phpPids {
            if ProcessExist(pp)
                try ProcessClose(pp)
        }

        ; 3. ОДИН паралельний цикл очікування + примусове добивання залишків PHP та Nginx
        stopStart := A_TickCount
        phpForceDone := false
        nginxCloseDone := false
        nginxForceDone := false
        lastMysqlAttempt := stopStart
        mysqlRetry1Done := false
        mysqlRetry2Done := false

        loop {
            elapsed := A_TickCount - stopStart

            phpAlive := false
            for pp in phpPids {
                if ProcessExist(pp) {
                    phpAlive := true
                    break
                }
            }
            if phpAlive && !phpForceDone && elapsed >= 350 {
                phpForceDone := true
                for pp in phpPids
                    ForceKillPidTree(pp)
                phpAlive := false
            }

            nginxAlive := false
            for np in nginxPids {
                if ProcessExist(np) {
                    nginxAlive := true
                    break
                }
            }
            if nginxAlive && !nginxCloseDone && elapsed >= 900 {
                nginxCloseDone := true
                for proc in FindProcessesByDir(["nginx.exe"], binDir)
                    PushUniquePid(nginxPids, proc.pid)
                for np in nginxPids {
                    if ProcessExist(np)
                        try ProcessClose(np)
                }
            }
            if nginxAlive && !nginxForceDone && elapsed >= 1500 {
                nginxForceDone := true
                for np in nginxPids
                    ForceKillPidTree(np)
                nginxAlive := false
            }

            mysqlAlive := false
            for mp in mysqlPids {
                if ProcessExist(mp) {
                    mysqlAlive := true
                    break
                }
            }
            if mysqlAlive && FileExist(MysqlAdminExe) {
                if !mysqlShutdownSent && (A_TickCount - lastMysqlAttempt >= 250) {
                    lastMysqlAttempt := A_TickCount
                    mysqlShutdownSent := SendMysqlShutdown(mysqlCandidatePorts)
                } else if mysqlShutdownSent && !mysqlRetry1Done && elapsed >= 3000 {
                    mysqlRetry1Done := true
                    SendMysqlShutdown(mysqlCandidatePorts)
                } else if mysqlShutdownSent && !mysqlRetry2Done && elapsed >= 7500 {
                    mysqlRetry2Done := true
                    SendMysqlShutdown(mysqlCandidatePorts)
                }
            }

            if !phpAlive && !nginxAlive && !mysqlAlive
                break
            if !phpAlive && !nginxAlive && elapsed >= 15000
                break

            Sleep(40)
        }

        ; 4. Контрольний фінальний прохід: жодного осиротілого php-cgi.exe або nginx.exe у BaseDir\bin
        for proc in FindProcessesByDir(["php-cgi.exe", "nginx.exe"], binDir) {
            ForceKillPidTree(proc.pid)
        }

        NginxPID := 0
        if FileExist(nginxPidFile)
            try FileDelete(nginxPidFile)

        remainingMysql := false
        for mp in mysqlPids {
            if ProcessExist(mp) {
                remainingMysql := true
                break
            }
        }
        if remainingMysql {
            stopFailed := true
        } else {
            MysqlPID := 0
            if FileExist(MysqlPidFile)
                try FileDelete(MysqlPidFile)
        }

        ServerStarted := false

    } finally {
        IsStopping := false
    }

    if stopFailed {
        lastMysqlErr := ReadLastLogLine(LogsDir "\mysql_error.log")
        MsgBox(
            L(
                "PHP та Nginx зупинено, але не вдалося штатно зупинити MariaDB (можливо, змінено пароль root, процес завис або ще записує дані)."
                . "`n`nНовий процес не запускатиметься, щоб не пошкодити бази даних."
                . (lastMysqlErr != "" ? "`n`n" lastMysqlErr : "")
                . "`n`nПеревір logs/mysql_error.log.",
                "PHP and Nginx stopped, but MariaDB could not be stopped cleanly."
                . "`n`nA new process will not be started to protect your databases."
                . (lastMysqlErr != "" ? "`n`n" lastMysqlErr : "")
                . "`n`nCheck logs/mysql_error.log."
            ),
            "UAServer",
            "Iconx"
        )
        return false
    }

    return true
}

; ============================================================
; ВІДКРИТИ САЙТ / МЕНЮ ТРЕЮ
; ============================================================

OpenSite(folder) {
    global CurPort

    portSuffix := CurPort = 80 ? "" : ":" CurPort
    Run("http://localhost" portSuffix "/" UriEncodePath(folder) "/")
}

CreateSiteHandler(folder) {
    return (*) => OpenSite(folder)
}

BuildSitesMenu() {
    sitesMenu := Menu()
    sites := GetSiteList()

    if sites.Length = 0 {
        sitesMenu.Add(L("(немає сайтів)", "(no websites)"), (*) => 0)
        return sitesMenu
    }

    for site in sites
        sitesMenu.Add(site.name, CreateSiteHandler(site.folder))

    return sitesMenu
}

UpdateMenu() {
    global CurPort, WwwDir, LogsDir, CurPHP

    tray := A_TrayMenu
    tray.Delete()

    portSuffix := CurPort = 80 ? "" : ":" CurPort

    tray.Add(
        L("🌍 Відкрити localhost", "🌍 Open localhost"),
        (*) => Run("http://localhost" portSuffix "/")
    )

    tray.Add(
        L("🗄 phpMyAdmin", "🗄 phpMyAdmin"),
        (*) => Run("http://localhost" portSuffix "/phpmyadmin/")
    )

    tray.Add(
        L("🔁 Синхронізувати сервери...", "🔁 Sync servers..."),
        ShowSyncWindow
    )

    tray.Add()

    sitesMenu := BuildSitesMenu()
    tray.Add(L("📁 Мої сайти", "📁 My sites"), sitesMenu)

    tray.Add()

    phpMenu := Menu()
    phpMenu.Add("PHP 7.4", (*) => SetPHP("7.4"))
    phpMenu.Add("PHP 8.5", (*) => SetPHP("8.5"))

    if CurPHP = "7.4"
        phpMenu.Check("PHP 7.4")
    else
        phpMenu.Check("PHP 8.5")

    tray.Add(L("⚙ Версія PHP", "⚙ PHP version"), phpMenu)

    tray.Add(
        L("📝 Відкрити php.ini", "📝 Open php.ini"),
        OpenPhpIni
    )

    tray.Add()

    tray.Add(
        L("🔄 Перезапустити сервер", "🔄 Restart server"),
        (*) => StartServer(false)
    )

    tray.Add(
        L("⏹ Зупинити сервер", "⏹ Stop server"),
        StopServer
    )

    tray.Add()

    tray.Add(
        L("📂 Відкрити www", "📂 Open www"),
        (*) => Run('explorer.exe "' WwwDir '"')
    )

    tray.Add(
        L("📂 Відкрити logs", "📂 Open logs"),
        (*) => Run('explorer.exe "' LogsDir '"')
    )

    tray.Add(
        L("📌 Ярлик на робочий стіл", "📌 Create desktop shortcut"),
        (*) => CreateDesktopShortcut(true)
    )

    tray.Add()

    tray.Add(L("🌐 Мова", "🌐 Language"), ShowLanguageSelector)
    tray.Add(L("⬆ Перевірити оновлення", "⬆ Check for updates"), (*) => CheckForUpdates(false))

    tray.Add()

    tray.Add(L("ℹ Про програму", "ℹ About"), ShowAbout)
    tray.Add(L("❌ Вийти", "❌ Exit"), ExitUAServer)
}

ShowAbout(*) {
    global AppVersion, AppBuildTag, CurPort, MysqlPort

    MsgBox(
        "UAServer Free " AppVersion " (" AppBuildTag ")"
        . "`n`n"
        . L(
            "Надшвидкий портативний локальний сервер."
            . "`nNginx + PHP FastCGI Pool (JIT) + MariaDB + phpMyAdmin + Sync."
            . "`nHTTP порт: " CurPort " | MariaDB порт: " MysqlPort,
            "High-speed portable local server."
            . "`nNginx + PHP FastCGI Pool (JIT) + MariaDB + phpMyAdmin + Sync."
            . "`nHTTP port: " CurPort " | MariaDB port: " MysqlPort
        ),
        "UAServer Free",
        "Iconi"
    )
}

; ============================================================
; АВТООНОВЛЕННЯ З GITHUB (З ПРОГРЕСОМ І ШВИДКІСТЮ МБ/С)
; ============================================================

CompareBuildVersions(remoteTag, localTag) {
    rClean := RegExReplace(remoteTag, "^v", "")
    lClean := RegExReplace(localTag, "^v", "")

    ; Відкидаємо суфікс типу -portable-32 і порівнюємо числові сегменти
    if RegExMatch(rClean, "^([\d\.]+)-portable-(\d+)$", &rm)
        rClean := rm[1] "." rm[2]
    if RegExMatch(lClean, "^([\d\.]+)-portable-(\d+)$", &lm)
        lClean := lm[1] "." lm[2]

    rParts := StrSplit(RegExReplace(rClean, "[^\d\.]", ""), ".")
    lParts := StrSplit(RegExReplace(lClean, "[^\d\.]", ""), ".")
    maxLen := Max(rParts.Length, lParts.Length)

    loop maxLen {
        rv := A_Index <= rParts.Length && IsInteger(rParts[A_Index]) ? Integer(rParts[A_Index]) : 0
        lv := A_Index <= lParts.Length && IsInteger(lParts[A_Index]) ? Integer(lParts[A_Index]) : 0
        if rv > lv
            return 1
        if rv < lv
            return -1
    }
    return 0
}

CheckForUpdates(silent := true) {
    global AppVersion, AppBuildTag, UpdateIsRunning

    if UpdateIsRunning
        return

    apiUrl := "https://api.github.com/repos/portallcomua/uaserver/releases/latest"
    fallbackZip := "https://github.com/portallcomua/uaserver/releases/latest/download/UAServer-Full.zip"

    try {
        request := ComObject("WinHttp.WinHttpRequest.5.1")
        request.SetTimeouts(1500, 1500, 3000, 3000)
        request.Open("GET", apiUrl, false)
        request.SetRequestHeader("User-Agent", "UAServer-Free/" AppVersion)
        request.SetRequestHeader("Accept", "application/vnd.github+json")
        request.Send()

        if request.Status != 200 {
            if !silent
                MsgBox(L("Не вдалося перевірити оновлення на GitHub.", "Failed to check GitHub updates."), "UAServer Free", "Icon!")
            return
        }

        responseText := request.ResponseText
        if !RegExMatch(responseText, '"tag_name"\s*:\s*"([^"]+)"', &match) {
            if !silent
                MsgBox(L("У вас актуальна версія: " AppBuildTag, "You have the latest version: " AppBuildTag), "UAServer Free", "Iconi")
            return
        }

        latestTag := match[1]
        cmp := CompareBuildVersions(latestTag, AppBuildTag)

        if cmp > 0 {
            downloadUrl := fallbackZip
            if RegExMatch(responseText, '"browser_download_url"\s*:\s*"([^"]*UAServer-Full\.zip)"', &dlMatch)
                downloadUrl := dlMatch[1]

            answer := MsgBox(
                L(
                    "Доступна нова версія: " latestTag
                    . "`nПоточна версія: " AppBuildTag
                    . "`n`nЗавантажити й оновити UAServer автоматично з GitHub?"
                    . "`n(Ваші сайти www, бази даних bin\mysql\data та settings.ini збережуться.)",
                    "New version available: " latestTag
                    . "`nCurrent version: " AppBuildTag
                    . "`n`nDownload and update UAServer automatically from GitHub?"
                    . "`n(Your www sites, bin\mysql\data databases and settings.ini will be preserved.)"
                ),
                "UAServer Free",
                "YesNo Iconi"
            )

            if answer = "Yes"
                StartGitHubAutoUpdate(downloadUrl, latestTag)
        } else if !silent {
            MsgBox(
                L("У вас встановлена найновіша версія (" AppBuildTag ").", "You already have the latest version (" AppBuildTag ")."),
                "UAServer Free",
                "Iconi"
            )
        }
    } catch {
        if !silent
            MsgBox(L("Немає з'єднання з GitHub.", "Unable to connect to GitHub."), "UAServer Free", "Icon!")
    }
}

StartGitHubAutoUpdate(downloadUrl, targetTag) {
    global UpdateGuiRef, UpdateIsRunning, UpdateWorkerPID
    global UpdateStatusPath, UpdatePs1Path, UpdateZipPath, BaseDir

    if UpdateIsRunning
        return

    if !StopServer()
        return

    UpdateIsRunning := true
    stamp := A_TickCount
    UpdateZipPath := A_Temp "\UAServer-Update-" stamp ".zip"
    UpdatePs1Path := A_Temp "\UAServer-Update-" stamp ".ps1"
    UpdateStatusPath := A_Temp "\UAServer-Update-Status-" stamp ".txt"

    updGui := Gui("+AlwaysOnTop -MaximizeBox", L("Оновлення UAServer з GitHub", "Updating UAServer from GitHub"))
    UpdateGuiRef := updGui
    updGui.SetFont("s10", "Segoe UI")

    statusLbl := updGui.AddText("w500", L("Підготовка до завантаження " targetTag "...", "Preparing to download " targetTag "..."))
    speedLbl := updGui.AddText("xm y+4 w500 c155b91", L("Швидкість: вимірювання...", "Speed: measuring..."))
    progBar := updGui.AddProgress("xm y+8 w500 h18 Range0-100", 2)

    updGui.OnEvent("Close", (*) => 0)
    updGui.Show("AutoSize Center")

    psUrl := StrReplace(downloadUrl, "'", "''")
    psZip := StrReplace(UpdateZipPath, "'", "''")
    psStatus := StrReplace(UpdateStatusPath, "'", "''")
    psBase := StrReplace(BaseDir, "'", "''")
    psStage := StrReplace(A_Temp "\UAServer-UpdStage-" stamp, "'", "''")
    psTag := StrReplace(targetTag, "'", "''")

    ps := "$ErrorActionPreference = 'Stop'`r`n"
        . "$ProgressPreference = 'SilentlyContinue'`r`n"
        . "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12`r`n"
        . "Add-Type -AssemblyName System.Net.Http`r`n"
        . "Add-Type -AssemblyName System.IO.Compression.FileSystem`r`n"
        . "$statusFile = '" psStatus "'`r`n"
        . "function Set-Status([string]$text) { [System.IO.File]::WriteAllText($statusFile, $text, [System.Text.Encoding]::UTF8) }`r`n"
        . "try {`r`n"
        . "    Set-Status 'DOWNLOAD|2|Завантаження оновлення " psTag " з GitHub...|Підключення...'`r`n"
        . "    $handler = New-Object System.Net.Http.HttpClientHandler`r`n"
        . "    $handler.AllowAutoRedirect = $true`r`n"
        . "    $client = New-Object System.Net.Http.HttpClient($handler)`r`n"
        . "    $client.Timeout = [TimeSpan]::FromMinutes(30)`r`n"
        . "    $client.DefaultRequestHeaders.UserAgent.ParseAdd('UAServer-AutoUpdater/8.5.12')`r`n"
        . "    $resp = $client.GetAsync('" psUrl "', [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()`r`n"
        . "    $resp.EnsureSuccessStatusCode()`r`n"
        . "    $total = $resp.Content.Headers.ContentLength`r`n"
        . "    $stream = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()`r`n"
        . "    $fs = [System.IO.File]::Create('" psZip "')`r`n"
        . "    $buf = New-Object byte[] 262144`r`n"
        . "    $readTotal = [int64]0`r`n"
        . "    $lastBytes = [int64]0`r`n"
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
        . "                $pct = [math]::Min(75, [int](($readTotal * 75) / $total))`r`n"
        . "                Set-Status ('DOWNLOAD|' + $pct + '|Завантаження: ' + $mb + ' / ' + $totMb + ' МБ|Швидкість: ' + $speedStr)`r`n"
        . "            } else {`r`n"
        . "                Set-Status ('DOWNLOAD|40|Завантаження: ' + $mb + ' МБ|Швидкість: ' + $speedStr)`r`n"
        . "            }`r`n"
        . "        }`r`n"
        . "    }`r`n"
        . "    $fs.Close(); $stream.Close(); $resp.Dispose(); $client.Dispose()`r`n"
        . "    Set-Status 'APPLY|80|Розпакування та оновлення компонентів (www та data збережено)...|Встановлення...'`r`n"
        . "    if (Test-Path '" psStage "') { Remove-Item '" psStage "' -Recurse -Force }`r`n"
        . "    [System.IO.Compression.ZipFile]::ExtractToDirectory('" psZip "', '" psStage "')`r`n"
        . "    foreach ($d in @('app','start','bin\nginx','bin\php85','bin\php74','bin\phpmyadmin')) {`r`n"
        . "        $s = Join-Path '" psStage "' $d`r`n"
        . "        $t = Join-Path '" psBase "' $d`r`n"
        . "        if (Test-Path $s) { New-Item -ItemType Directory -Force -Path $t | Out-Null; Copy-Item ($s + '\*') $t -Recurse -Force }`r`n"
        . "    }`r`n"
        . "    foreach ($md in @('bin\mysql\bin','bin\mysql\lib','bin\mysql\share')) {`r`n"
        . "        $s = Join-Path '" psStage "' $md`r`n"
        . "        $t = Join-Path '" psBase "' $md`r`n"
        . "        if (Test-Path $s) { New-Item -ItemType Directory -Force -Path $t | Out-Null; Copy-Item ($s + '\*') $t -Recurse -Force }`r`n"
        . "    }`r`n"
        . "    foreach ($f in @('logo.ico','README.txt')) {`r`n"
        . "        $s = Join-Path '" psStage "' $f`r`n"
        . "        if (Test-Path $s) { Copy-Item $s (Join-Path '" psBase "' $f) -Force }`r`n"
        . "    }`r`n"
        . "    if (Test-Path (Join-Path '" psStage "' 'UAServer.exe')) {`r`n"
        . "        Copy-Item (Join-Path '" psStage "' 'UAServer.exe') (Join-Path '" psBase "' 'UAServer.exe.new') -Force`r`n"
        . "    }`r`n"
        . "    Remove-Item '" psStage "' -Recurse -Force -ErrorAction SilentlyContinue`r`n"
        . "    Remove-Item '" psZip "' -Force -ErrorAction SilentlyContinue`r`n"
        . "    Set-Status 'DONE|100|Оновлення готове до перезапуску!|Завершення...'`r`n"
        . "} catch {`r`n"
        . "    if ($fs) { try { $fs.Close() } catch {} }`r`n"
        . "    if ($stream) { try { $stream.Close() } catch {} }`r`n"
        . "    if ($resp) { try { $resp.Dispose() } catch {} }`r`n"
        . "    if ($client) { try { $client.Dispose() } catch {} }`r`n"
        . "    Set-Status ('ERROR|0|' + $_.Exception.Message + '|Помилка')`r`n"
        . "    exit 1`r`n"
        . "}`r`n"

    FileAppend(ps, UpdatePs1Path, "UTF-8")
    UpdateWorkerPID := 0
    Run('powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "' UpdatePs1Path '"', , "Hide", &UpdateWorkerPID)
    UpdateTimerFn := (*) => PollGitHubUpdate(statusLbl, speedLbl, progBar)
    SetTimer(UpdateTimerFn, 200)
}

PollGitHubUpdate(statusLbl, speedLbl, progBar) {
    global UpdateWorkerPID, UpdateStatusPath, UpdatePs1Path, UpdateZipPath
    global UpdateGuiRef, UpdateIsRunning, UpdateTimerFn, BaseDir, IsExiting

    if FileExist(UpdateStatusPath) {
        try {
            line := Trim(FileRead(UpdateStatusPath, "UTF-8"))
            parts := StrSplit(line, "|", , 4)
            if parts.Length >= 3 {
                state := parts[1]
                pct := IsInteger(parts[2]) ? Integer(parts[2]) : 0
                statusLbl.Value := parts[3]
                if parts.Length >= 4
                    speedLbl.Value := parts[4]
                progBar.Value := pct

                if state = "DONE" {
                    if IsObject(UpdateTimerFn)
                        SetTimer(UpdateTimerFn, 0)
                    try FileDelete(UpdateStatusPath)
                    try FileDelete(UpdatePs1Path)
                    if IsObject(UpdateGuiRef) {
                        try UpdateGuiRef.Destroy()
                        UpdateGuiRef := 0
                    }

                    ; Очищуємо кеш конфігурацій перед першим запуском нової версії
                    SafeIniWrite("", BaseDir "\settings.ini", "Cache", "ConfigSig")

                    newExe := BaseDir "\UAServer.exe.new"
                    curExe := BaseDir "\UAServer.exe"
                    if A_IsCompiled && FileExist(newExe) {
                        psNew := StrReplace(newExe, "'", "''")
                        psCur := StrReplace(curExe, "'", "''")
                        psDir := StrReplace(BaseDir, "'", "''")
                        swapCmd := "Start-Sleep -Milliseconds 800; for($i=0;$i -lt 10;$i++){try{Move-Item -LiteralPath '" psNew "' -Destination '" psCur "' -Force;break}catch{Start-Sleep -Milliseconds 400}}; Start-Process -FilePath '" psCur "' -WorkingDirectory '" psDir "'"
                        Run('powershell.exe -NoLogo -NoProfile -WindowStyle Hidden -Command "' swapCmd '"', BaseDir, "Hide")
                    } else {
                        Run('"' A_AhkPath '" "' A_ScriptFullPath '"', BaseDir)
                    }

                    IsExiting := true
                    ExitApp()
                    return
                } else if state = "ERROR" {
                    if IsObject(UpdateTimerFn)
                        SetTimer(UpdateTimerFn, 0)
                    UpdateIsRunning := false
                    try FileDelete(UpdateStatusPath)
                    try FileDelete(UpdatePs1Path)
                    try FileDelete(UpdateZipPath)
                    if IsObject(UpdateGuiRef) {
                        try UpdateGuiRef.Destroy()
                        UpdateGuiRef := 0
                    }
                    MsgBox(L("Помилка автооновлення:`n", "Auto-update error:`n") . parts[3], "UAServer Free", "Iconx")
                    return
                }
            }
        } catch {
        }
    }

    if UpdateWorkerPID && !ProcessExist(UpdateWorkerPID) && UpdateIsRunning {
        if IsObject(UpdateTimerFn)
            SetTimer(UpdateTimerFn, 0)
        UpdateIsRunning := false
        if IsObject(UpdateGuiRef) {
            try UpdateGuiRef.Destroy()
            UpdateGuiRef := 0
        }
        MsgBox(L("Процес оновлення несподівано завершився.", "Update process terminated unexpectedly."), "UAServer Free", "Iconx")
    }
}

; ============================================================
; ВИХІД ТА ОБРОБКА ЗАВЕРШЕННЯ СЕСІЇ WINDOWS
; ============================================================

OnQueryEndSession(wParam, lParam, msg, hwnd) {
    return 1
}

OnEndSession(wParam, lParam, msg, hwnd) {
    global IsExiting
    if wParam && !IsExiting {
        IsExiting := true
        StopServer()
    }
    return 0
}

OnAppExit(ExitReason, ExitCode) {
    global IsExiting
    if IsExiting
        return 0

    IsExiting := true
    if ExitReason != "Single" {
        if !StopServer() && ExitReason = "Menu" {
            IsExiting := false
            return 1
        }
    }
    return 0
}

ExitUAServer(*) {
    global IsExiting
    IsExiting := true
    if !StopServer() {
        IsExiting := false
        return
    }
    ExitApp()
}

; ============================================================
; ЗАПУСК ПРОГРАМИ
; ============================================================

LoadSettings()

UpdatePaths()
CreateDesktopShortcut(false)

iconPath := BaseDir "\logo.ico"

if FileExist(iconPath)
    TraySetIcon(iconPath)

SetFastBootTrayMenu()
StartServer(true)
