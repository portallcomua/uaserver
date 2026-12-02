#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent()

; ============================================================
; UAServer Free 8.5.5
; Портативний локальний сервер (Nginx + PHP + MariaDB + phpMyAdmin)
; Оптимізовано для швидкого запуску, стабільної роботи на флешці
; та безпомилкового перенесення між ПК / дисками / папками
; ============================================================

global AppName := "UAServer Free"
global AppVersion := "8.5.5"
global BaseDir := RTrim(A_ScriptDir, "\/")

global DefaultHttpPort := 80
global DefaultPhpPort := 9000
global DefaultMysqlPort := 3306
global PhpWorkerCount := 4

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
global LogsDir := BaseDir "\logs"
global HomeDir := BaseDir "\www\_uaserver-home"
global CaCertFile := BaseDir "\app\cacert.pem"

global StartDir := BaseDir "\start"
global StartPage := StartDir "\index.html"
global StartCache := StartDir "\server-content.html"

global NginxExe := NginxDir "\nginx.exe"
global PhpExe := PhpDir "\php-cgi.exe"
global MysqlExe := MysqlDir "\bin\mysqld.exe"
global MysqlAdminExe := MysqlDir "\bin\mysqladmin.exe"
global MysqlClientExe := MysqlDir "\bin\mysql.exe"

global NginxConf := NginxDir "\conf\nginx.conf"
global PhpIni := PhpDir "\php.ini"
global MysqlIni := MysqlDir "\my.ini"
global MysqlPidFile := LogsDir "\mysqld.pid"

global NginxPID := 0
global PhpWorkers := []
global MysqlPID := 0
global ServerStarted := false
global IsStopping := false
global IsExiting := false
global LanguageGuiRef := 0

; ============================================================
; ПЕРЕКЛАД І ПОЧАТКОВА МОВА (ДО ПЕРЕВІРКИ МЮТЕКСУ)
; ============================================================

L(uk, en) {
    global Language
    return Language = "uk" ? uk : en
}

DetectInitialLanguage() {
    global Language, BaseDir, AvailableLanguages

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

; Захист від одночасного запуску копій з різних дисків/папок.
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
            "UAServer Free вже запущений. Знайдіть його значок біля годинника Windows.",
            "UAServer Free is already running. Check its icon in the Windows system tray."
        ),
        "UAServer Free",
        "Iconi"
    )
    ExitApp()
}

; Гарантоване штатне завершення при виході або вимкненні Windows
OnExit(OnAppExit)
OnMessage(0x0011, OnQueryEndSession)
OnMessage(0x0016, OnEndSession)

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
    if FileExist(cleaned) || DirExist(cleaned)
        cleaned := GetLongPath(cleaned)
    return StrLower(cleaned)
}

; Повертає шлях з прямими слешами. Якщо шлях містить кирилицю/не-ASCII,
; намагається взяти короткий 8.3 ASCII-шлях (для сумісності на NTFS/FAT32).
PortableIniPath(path) {
    if HasNonAscii(path) {
        shortPath := GetShortPath(path)
        if !HasNonAscii(shortPath)
            return NginxPath(shortPath)
    }
    return NginxPath(path)
}

WriteTextFile(path, content) {
    SplitPath(path, , &parentDir)

    if parentDir != "" && !DirExist(parentDir)
        DirCreate(parentDir)

    if FileExist(path)
        FileDelete(path)

    FileAppend(content, path, "UTF-8-RAW")
}

; ============================================================
; МЕРЕЖЕВІ ПОРТИ (WINSOCK2, БЕЗ ЗОВНІШНІХ УТИЛІТ)
; ============================================================

IsTcpPortFree(port) {
    wsaData := Buffer(512, 0)
    if DllCall("ws2_32\WSAStartup", "ushort", 0x0202, "ptr", wsaData, "int") != 0
        return true

    isFree := true

    try {
        ; Перевіряємо IPv4 (0.0.0.0) з SO_EXCLUSIVEADDRUSE
        sock4 := DllCall("ws2_32\socket", "int", 2, "int", 1, "int", 6, "ptr")
        if sock4 != -1 {
            opt := Buffer(4, 0)
            NumPut("int", 1, opt, 0)
            DllCall("ws2_32\setsockopt", "ptr", sock4, "int", 0xFFFF, "int", -5, "ptr", opt, "int", 4, "int")

            addr4 := Buffer(16, 0)
            NumPut("ushort", 2, addr4, 0)
            portNet := ((port & 0xFF) << 8) | ((port >> 8) & 0xFF)
            NumPut("ushort", portNet, addr4, 2)
            NumPut("uint", 0, addr4, 4)

            if DllCall("ws2_32\bind", "ptr", sock4, "ptr", addr4, "int", 16, "int") != 0
                isFree := false

            DllCall("ws2_32\closesocket", "ptr", sock4)
        }

        ; Додатково перевіряємо IPv6 (::), якщо стек IPv6 активний
        if isFree {
            sock6 := DllCall("ws2_32\socket", "int", 23, "int", 1, "int", 6, "ptr")
            if sock6 != -1 {
                opt6 := Buffer(4, 0)
                NumPut("int", 1, opt6, 0)
                DllCall("ws2_32\setsockopt", "ptr", sock6, "int", 0xFFFF, "int", -5, "ptr", opt6, "int", 4, "int")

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

    IniWrite(lang, BaseDir "\settings.ini", "General", "Language")

    UpdateMenu()
    BuildStartPage(false)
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

    IniWrite(version, BaseDir "\settings.ini", "General", "PHP")
    StartServer()
}

; ============================================================
; ШЛЯХИ
; ============================================================

UpdatePaths() {
    global BaseDir, CurPHP
    global NginxDir, PhpDir, MysqlDir, PhpMyAdminDir
    global WwwDir, TmpDir, LogsDir, HomeDir, CaCertFile
    global StartDir, StartPage, StartCache
    global NginxExe, PhpExe, MysqlExe, MysqlAdminExe, MysqlClientExe
    global NginxConf, PhpIni, MysqlIni, MysqlPidFile

    NginxDir := BaseDir "\bin\nginx"

    phpFolder := CurPHP = "8.5" ? "php85" : "php74"
    PhpDir := BaseDir "\bin\" phpFolder

    MysqlDir := BaseDir "\bin\mysql"
    PhpMyAdminDir := BaseDir "\bin\phpmyadmin"

    WwwDir := BaseDir "\www"
    TmpDir := BaseDir "\tmp"
    LogsDir := BaseDir "\logs"

    HomeDir := WwwDir "\_uaserver-home"
    CaCertFile := BaseDir "\app\cacert.pem"

    StartDir := BaseDir "\start"
    StartPage := StartDir "\index.html"
    StartCache := StartDir "\server-content.html"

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
}

CreateDirs() {
    global TmpDir, LogsDir, WwwDir, HomeDir
    global NginxDir, StartDir, PhpMyAdminDir

    dirs := [
        TmpDir,
        TmpDir "\session",
        LogsDir,
        WwwDir,
        HomeDir,
        NginxDir "\logs",
        NginxDir "\temp",
        PhpMyAdminDir "\tmp",
        StartDir
    ]

    for dir in dirs {
        if !DirExist(dir)
            DirCreate(dir)
    }
}

; ============================================================
; PHP.INI (ПОРТАТИВНИЙ + ШВИДКІСНИЙ + 7.4/8.5 СУМІСНИЙ)
; ============================================================

WritePhpConfig() {
    global PhpDir, PhpIni, TmpDir, LogsDir, CaCertFile, CurPHP, MysqlPort

    if FileExist(PhpIni)
        return RefreshPortablePhpConfig()

    extDir := PortableIniPath(PhpDir "\ext")
    sessionDir := PortableIniPath(TmpDir "\session")
    tempDir := PortableIniPath(TmpDir)
    errorLog := PortableIniPath(LogsDir "\php_error.log")

    isPhp74 := (CurPHP = "7.4")
    gdLine := FileExist(PhpDir "\ext\php_gd2.dll") ? "extension=gd2" : "extension=gd"
    opcacheDll := FileExist(PhpDir "\ext\php_opcache.dll") ? "zend_extension=opcache`n" : ""
    tz := isPhp74 ? "Europe/Kiev" : "Europe/Kyiv"
    errReporting := isPhp74
        ? "E_ALL & ~E_NOTICE & ~E_WARNING & ~E_DEPRECATED & ~E_STRICT"
        : "E_ALL & ~E_NOTICE & ~E_WARNING & ~E_DEPRECATED"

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
        . "realpath_cache_size = 4096K`n"
        . "realpath_cache_ttl = 600`n"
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
        . "session.gc_divisor = 100`n"
        . "session.gc_maxlifetime = 1440`n"
        . "extension_dir = " q extDir q "`n"
        . opcacheDll
        . "extension=curl`n"
        . gdLine "`n"
        . "extension=mbstring`n"
        . "extension=openssl`n"
        . "extension=zip`n"
        . "extension=fileinfo`n"
        . "extension=intl`n"
        . "extension=mysqli`n"
        . "extension=pdo_mysql`n"
        . "opcache.enable=1`n"
        . "opcache.enable_cli=1`n"
        . "opcache.memory_consumption=128`n"
        . "opcache.interned_strings_buffer=16`n"
        . "opcache.max_accelerated_files=20000`n"
        . "opcache.revalidate_freq=2`n"

    if FileExist(CaCertFile) {
        caPath := PortableIniPath(CaCertFile)
        conf .= "curl.cainfo = " q caPath q "`n"
            . "openssl.cafile = " q caPath q "`n"
    }

    WriteTextFile(PhpIni, conf)
    return true
}

; Оновлює портативні шляхи та сумісність у наявному php.ini,
; зберігаючи інші налаштування користувача.
RefreshPortablePhpConfig() {
    global PhpIni, PhpDir, TmpDir, LogsDir, CaCertFile, CurPHP, MysqlPort

    try content := FileRead(PhpIni, "UTF-8")
    catch
        return false

    extDir := PortableIniPath(PhpDir "\ext")
    sessionDir := PortableIniPath(TmpDir "\session")
    tempDir := PortableIniPath(TmpDir)
    errorLog := PortableIniPath(LogsDir "\php_error.log")
    hasCa := FileExist(CaCertFile)
    caPath := hasCa ? PortableIniPath(CaCertFile) : ""

    hasGd2 := FileExist(PhpDir "\ext\php_gd2.dll")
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
    if hasOpcacheDll && !foundOpcacheZend
        newLines.Push('zend_extension=opcache')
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
; MYSQL / MARIADB CONFIG (БЕЗПЕЧНА ПОРТАТИВНІСТЬ + ШВИДКІСТЬ)
; ============================================================

WriteMysqlConfig() {
    global MysqlDir, MysqlIni, MysqlPort, MysqlPidFile
    global TmpDir, LogsDir

    basePath := PortableIniPath(MysqlDir)
    dataPath := PortableIniPath(MysqlDir "\data")
    tempPath := PortableIniPath(TmpDir)
    logPath := PortableIniPath(LogsDir "\mysql_error.log")
    pidPath := PortableIniPath(MysqlPidFile)

    ; Якщо шлях містить кирилицю і на носії (напр. exFAT) вимкнені 8.3 імена,
    ; використовуємо відносні шляхи від MysqlDir (WorkingDir) та datadir.
    if HasNonAscii(basePath) || HasNonAscii(dataPath) || HasNonAscii(tempPath) || HasNonAscii(logPath) {
        basePath := "."
        dataPath := "data"
        tempPath := "../../../tmp"
        logPath := "../../../logs/mysql_error.log"
        pidPath := "../../../logs/mysqld.pid"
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
        . "character-set-server=utf8mb4`n"
        . "collation-server=utf8mb4_unicode_ci`n"
        . "max_connections=100`n"
        . "max_allowed_packet=256M`n"
        . "tmp_table_size=64M`n"
        . "max_heap_table_size=64M`n"
        . "table_open_cache=400`n"
        . "thread_cache_size=16`n"
        . "default_storage_engine=InnoDB`n"
        . "innodb_buffer_pool_size=256M`n"
        . "innodb_log_buffer_size=16M`n"
        . "innodb_flush_log_at_trx_commit=2`n"
        . "innodb_lock_wait_timeout=50`n"
        . "innodb_buffer_pool_load_at_startup=OFF`n"
        . "innodb_buffer_pool_dump_at_shutdown=OFF`n"
        . "performance_schema=OFF`n"
        . "skip-external-locking`n"
        . "explicit_defaults_for_timestamp=true`n"
        . "sql_mode=NO_ENGINE_SUBSTITUTION`n"

    WriteTextFile(MysqlIni, conf)
}

; ============================================================
; PHPMYADMIN CONFIG (СИНХРОНІЗАЦІЯ З ПОРТОМ MARIADB)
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

    ; Якщо файл уже є і користувач змінив пароль/налаштування вручну,
    ; оновлюємо лише host/port/TempDir, не затираючи інші правки.
    if FileExist(configPath) {
        try {
            existing := FileRead(configPath, "UTF-8")
            updated := existing
            if RegExMatch(updated, "\$cfg\['Servers'\]\[\$i\]\['port'\]")
                updated := RegExReplace(updated, "\$cfg\['Servers'\]\[\$i\]\['port'\]\s*=\s*[^;]+;", "$cfg['Servers'][$i]['port'] = '" MysqlPort "';")
            else if InStr(updated, "['host']")
                updated := RegExReplace(updated, "(\$cfg\['Servers'\]\[\$i\]\['host'\]\s*=[^;]+;)", "$1`n$cfg['Servers'][$i]['port'] = '" MysqlPort "';")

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
; NGINX CONFIG (ВІДНОСНІ ШЛЯХИ + WORKER POOL + GZIP + CLEAN URL)
; ============================================================

WriteNginxConfig() {
    global NginxDir, NginxConf, CurPort, PhpWorkers

    upstreamServers := ""
    for worker in PhpWorkers
        upstreamServers .= "        server 127.0.0.1:" worker.port " max_fails=0;`n"

    ; Усі шляхи в nginx.conf відносні від WorkingDir = NginxDir (-p .),
    ; тому Nginx працює навіть у папках з кирилицею, пробілами та на будь-якій літері диска.
    conf := "worker_processes 1;`n"
        . "pid logs/nginx.pid;`n"
        . "error_log ../../logs/nginx_error.log warn;`n"
        . "`n"
        . "events {`n"
        . "    worker_connections 1024;`n"
        . "}`n"
        . "`n"
        . "http {`n"
        . "    include conf/mime.types;`n"
        . "    default_type application/octet-stream;`n"
        . "    charset utf-8;`n"
        . "    sendfile on;`n"
        . "    tcp_nopush on;`n"
        . "    tcp_nodelay on;`n"
        . "    keepalive_timeout 30;`n"
        . "    client_max_body_size 1024M;`n"
        . "    client_body_timeout 1800;`n"
        . "    send_timeout 1800;`n"
        . "    access_log off;`n"
        . "`n"
        . "    gzip on;`n"
        . "    gzip_comp_level 4;`n"
        . "    gzip_min_length 1024;`n"
        . "    gzip_types text/plain text/css application/json application/javascript text/xml application/xml text/javascript image/svg+xml;`n"
        . "`n"
        . "    upstream php_upstream {`n"
        . "        least_conn;`n"
        . upstreamServers
        . "    }`n"
        . "`n"
        . "    server {`n"
        . "        listen " CurPort ";`n"
        . "        server_name localhost 127.0.0.1;`n"
        . "        root ../../www;`n"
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
        . "            alias ../phpmyadmin/;`n"
        . "            index index.php;`n"
        . "        }`n"
        . "`n"
        . "        location ~* ^/phpmyadmin/(.+\.php)$ {`n"
        . "            alias ../phpmyadmin/$1;`n"
        . "            if (!-f $request_filename) { return 404; }`n"
        . "            fastcgi_pass php_upstream;`n"
        . "            fastcgi_index index.php;`n"
        . "            include conf/fastcgi_params;`n"
        . "            fastcgi_param SCRIPT_FILENAME $request_filename;`n"
        . "            fastcgi_read_timeout 1800;`n"
        . "        }`n"
        . "`n"
        . "        location ~ \.php$ {`n"
        . "            try_files $uri =404;`n"
        . "            fastcgi_pass php_upstream;`n"
        . "            fastcgi_index index.php;`n"
        . "            include conf/fastcgi_params;`n"
        . "            fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;`n"
        . "            fastcgi_read_timeout 1800;`n"
        . "            fastcgi_buffers 16 16k;`n"
        . "            fastcgi_buffer_size 32k;`n"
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

    ; Використовуємо відносний --datadir=data з WorkingDir = MysqlDir,
    ; що працює незалежно від літери диска, пробілів або кирилиці в шляху.
    command := '"' installerExe '" --datadir=data --port=' MysqlPort ' --silent'
    result := RunWait(command, MysqlDir, "Hide")

    if result != 0 || !DirExist(systemTables) {
        ; Якщо ініціалізація порожньої папки зірвалася на півдорозі,
        ; прибираємо часткові файли, щоб наступний запуск не заблокувався.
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

    ; mariadb-install-db може створити окремий data\my.ini зі старим шляхом —
    ; прибираємо його, щоб завжди діяв портативний bin\mysql\my.ini.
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

ReadLastLogLine(logPath) {
    if !FileExist(logPath)
        return ""
    try {
        content := FileRead(logPath, "UTF-8")
        lines := StrSplit(content, "`n", "`r")
        idx := lines.Length
        while idx >= 1 {
            line := Trim(lines[idx])
            if line != "" && InStr(line, "[ERROR]")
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

CleanupStaleTempFiles() {
    global TmpDir, MysqlPidFile

    try {
        loop files TmpDir "\ib*.tmp"
            FileDelete(A_LoopFileFullPath)
    } catch {
    }

    if FileExist(MysqlPidFile)
        try FileDelete(MysqlPidFile)
}

; ============================================================
; ПОШУК ПРОЦЕСІВ САМЕ ЦЬОГО UASERVER
; ============================================================

FindProcessesByDir(exeNames, folderPath) {
    matches := []
    normFolder := NormalizeComparePath(folderPath)
    if normFolder = ""
        return matches

    nameFilter := ""
    for index, name in exeNames {
        if index > 1
            nameFilter .= " OR "
        nameFilter .= "Name='" name "'"
    }

    try {
        wmi := ComObjGet("winmgmts:\\.\root\cimv2")
        processes := wmi.ExecQuery(
            "SELECT ProcessId, Name, ExecutablePath FROM Win32_Process WHERE " nameFilter
        )

        for process in processes {
            actualPath := ""
            try actualPath := process.ExecutablePath
            if actualPath = ""
                continue

            normActual := NormalizeComparePath(actualPath)
            if SubStr(normActual, 1, StrLen(normFolder) + 1) = normFolder "\" {
                matches.Push({pid: process.ProcessId, path: normActual, name: process.Name})
            }
        }
    } catch {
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
; MYSQL: ПЕРЕВІРКА ГОТОВНОСТІ БАЗИ
; ============================================================

MysqlIsReady() {
    global MysqlClientExe, MysqlPort

    if IsTcpPortFree(MysqlPort)
        return false

    if !FileExist(MysqlClientExe)
        return false

    command := '"' MysqlClientExe '" --no-defaults --protocol=tcp --connect-timeout=3'
        . ' -u root -h 127.0.0.1 -P ' MysqlPort
        . ' -N -s -e "SELECT 1"'

    try {
        result := RunWait(command, A_ScriptDir, "Hide")
        return result = 0
    } catch {
        return false
    }
}

WaitForMysqlReady(timeoutMs := 30000, expectedPid := 0) {
    startedAt := A_TickCount

    while (A_TickCount - startedAt) < timeoutMs {
        if expectedPid && !ProcessExist(expectedPid)
            return false

        if MysqlIsReady()
            return true

        Sleep(250)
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
; КОНТЕНТ САЙТУ UASERVER + ФОНОВЕ ОНОВЛЕННЯ
; ============================================================

DownloadServerContent() {
    global AppVersion, StartCache

    url := "https://uaserver.pp.ua/server"

    try {
        request := ComObject("WinHttp.WinHttpRequest.5.1")
        request.SetTimeouts(1500, 1500, 3000, 3000)
        request.Open("GET", url, false)
        request.SetRequestHeader("User-Agent", "UAServer-Free/" AppVersion)
        request.Send()

        if request.Status = 200 {
            page := request.ResponseText
            fragment := ""

            if RegExMatch(page, 'is)<article\b[^>]*>(.*?)</article>', &articleMatch) {
                article := articleMatch[1]

                if RegExMatch(
                    article,
                    'is)<div\b[^>]*class="[^"]*\bentry-content\b[^"]*"[^>]*>(.*)',
                    &contentMatch
                ) {
                    fragment := contentMatch[1]
                } else {
                    fragment := article
                }
            }

            if fragment = "" {
                if RegExMatch(page, 'is)<main\b[^>]*>(.*?)</main>', &mainMatch)
                    fragment := mainMatch[1]
            }

            if fragment != "" {
                fragment := RegExReplace(fragment, "is)<script\b[^>]*>.*?</script>", "")
                fragment := RegExReplace(fragment, "is)<style\b[^>]*>.*?</style>", "")
                fragment := RegExReplace(fragment, "is)<nav\b[^>]*>.*?</nav>", "")
                fragment := RegExReplace(fragment, "is)<header\b[^>]*>.*?</header>", "")
                fragment := RegExReplace(fragment, "is)<footer\b[^>]*>.*?</footer>", "")
                fragment := RegExReplace(fragment, "is)<form\b[^>]*>.*?</form>", "")

                fragment := RegExReplace(
                    fragment,
                    'i)(src|href)="/',
                    '$1="https://uaserver.pp.ua/'
                )

                try WriteTextFile(StartCache, fragment)
                return fragment
            }
        }
    } catch {
    }

    if FileExist(StartCache) {
        try return FileRead(StartCache, "UTF-8")
    }

    return ""
}

RefreshRemoteContentBg(*) {
    oldCache := ""
    global StartCache

    if FileExist(StartCache) {
        try oldCache := FileRead(StartCache, "UTF-8")
    }

    newContent := DownloadServerContent()
    if newContent != "" && newContent != oldCache
        BuildStartPage(false)
}

; ============================================================
; СТАРТОВА СТОРІНКА (МИТТЄВЕ ФОРМУВАННЯ БЕЗ БЛОКУВАННЯ МЕРЕЖЕЮ)
; ============================================================

BuildStartPage(fetchRemote := false) {
    global HomeDir, Language, AppVersion
    global CurPHP, ServerStarted, CurPort, MysqlPort
    global StartDir, StartCache

    pagePath := HomeDir "\index.html"
    remoteContent := ""

    if fetchRemote {
        remoteContent := DownloadServerContent()
    } else if FileExist(StartCache) {
        try remoteContent := FileRead(StartCache, "UTF-8")
    }

    if remoteContent = "" {
        localStart := StartDir "\index.html"

        if FileExist(localStart) {
            try {
                localHtml := FileRead(localStart, "UTF-8")

                if RegExMatch(localHtml, "is)<body[^>]*>(.*?)</body>", &localMatch)
                    remoteContent := localMatch[1]
                else
                    remoteContent := localHtml
            }
        }
    }

    if remoteContent = "" {
        remoteContent := Language = "uk"
            ? "<h2>Вітаємо в UAServer Free!</h2><p>Локальний сервер працює автономно.</p>"
            : "<h2>Welcome to UAServer Free!</h2><p>The local server works offline.</p>"
    }

    sites := GetSiteList()
    siteHtml := ""

    if sites.Length = 0 {
        siteHtml := Language = "uk"
            ? "<p class='empty'>Поки що немає встановлених сайтів.</p>"
            : "<p class='empty'>No websites installed yet.</p>"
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
        "Середовище для розробки та тестування сайтів",
        "Your website development and testing environment"
    )

    contentTitle := L("Новини, повідомлення та пропозиції", "News, announcements and offers")
    sitesTitle := L("Мої локальні сайти", "My local websites")

    serverLabel := ServerStarted
        ? L("СЕРВЕР ЗАПУЩЕНО", "SERVER RUNNING")
        : L("СЕРВЕР ЗУПИНЕНО", "SERVER STOPPED")

    html := "<!DOCTYPE html>`n"
        . "<html lang='" Language "'>`n"
        . "<head>`n"
        . "<meta charset='utf-8'>`n"
        . "<meta name='viewport' content='width=device-width,initial-scale=1'>`n"
        . "<title>" pageTitle "</title>`n"
        . "<style>`n"
        . "*{box-sizing:border-box}`n"
        . "body{margin:0;background:#f2f5fa;color:#1e293b;font-family:Segoe UI,Arial,sans-serif}`n"
        . ".top{background:linear-gradient(120deg,#102b4e,#155b91);color:#fff;padding:30px 20px}`n"
        . ".wrap{max-width:1120px;margin:auto}`n"
        . ".brand{display:flex;align-items:center;justify-content:space-between;gap:15px;flex-wrap:wrap}`n"
        . ".brand-name{font-size:22px;font-weight:700;letter-spacing:.3px}`n"
        . ".version{font-size:12px;color:#c7def2}`n"
        . ".badge{font-size:11px;font-weight:700;letter-spacing:1px;padding:8px 13px;border-radius:30px;background:#176b55;color:#fff}`n"
        . ".badge.offline{background:#a33a3a}`n"
        . "h1{font-size:30px;margin:28px 0 8px;font-weight:700}`n"
        . ".subtitle{color:#d2e3f2;font-size:15px;margin:0}`n"
        . ".main{max-width:1120px;margin:25px auto;padding:0 18px}`n"
        . ".grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:15px}`n"
        . ".card{background:#fff;border:1px solid #e4eaf1;border-radius:13px;padding:19px;box-shadow:0 3px 12px rgba(20,45,75,.04)}`n"
        . ".card-head{display:flex;align-items:center;gap:11px;font-weight:700;font-size:15px}`n"
        . ".ico{width:38px;height:38px;display:flex;align-items:center;justify-content:center;border-radius:10px;background:#eaf3fc;font-size:19px}`n"
        . ".state{margin:12px 0 0 49px;color:#16815c;font-size:13px;font-weight:600}`n"
        . ".state.offline{color:#b45353}`n"
        . ".section{margin-top:24px}`n"
        . ".section-title{font-size:19px;font-weight:700;margin:0 0 14px}`n"
        . ".sites{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}`n"
        . ".site-item{display:flex;align-items:center;gap:12px;text-decoration:none;color:#26384c;background:#fff;border:1px solid #e4eaf1;padding:14px;border-radius:10px;transition:.15s}`n"
        . ".site-item:hover{border-color:#4b91c9;background:#f8fbff}`n"
        . ".site-icon{font-size:18px}`n"
        . ".site-arrow{margin-left:auto;color:#3982bd}`n"
        . ".empty{color:#64748b;font-size:14px}`n"
        . ".content{background:#fff;border:1px solid #e4eaf1;border-radius:13px;padding:22px;overflow:hidden;line-height:1.65}`n"
        . ".content img{max-width:100%;height:auto;border-radius:9px}`n"
        . ".content iframe{max-width:100%}`n"
        . ".content a{color:#1769aa}`n"
        . ".content h1,.content h2,.content h3{color:#193c60;margin-top:15px}`n"
        . ".content p{margin:10px 0}`n"
        . ".content table{max-width:100%;border-collapse:collapse}`n"
        . ".content td,.content th{padding:8px;border:1px solid #e2e8f0}`n"
        . ".quick{display:flex;gap:10px;flex-wrap:wrap;margin-top:19px}`n"
        . ".quick a{display:inline-block;padding:11px 16px;background:#1769aa;color:#fff;border-radius:8px;text-decoration:none;font-size:13px;font-weight:600}`n"
        . ".quick a:hover{background:#105486}`n"
        . "footer{text-align:center;color:#8492a5;font-size:12px;padding:28px 15px}`n"
        . "@media(max-width:700px){h1{font-size:24px}.grid{grid-template-columns:1fr}.sites{grid-template-columns:1fr}.top{padding:24px 18px}.content{padding:15px}}`n"
        . "</style>`n"
        . "</head>`n"
        . "<body>`n"
        . "<header class='top'><div class='wrap'>`n"
        . "<div class='brand'>`n"
        . "<div><div class='brand-name'>▣ UAServer Free</div>"
        . "<div class='version'>Version " AppVersion "</div></div>`n"
        . "<div class='badge " statusClass "'>" serverLabel "</div>`n"
        . "</div>`n"
        . "<h1>" headerTitle "</h1>`n"
        . "<p class='subtitle'>" headerSubtitle "</p>`n"
        . "</div></header>`n"
        . "<main class='main'>`n"
        . "<div class='grid'>`n"
        . "<div class='card'><div class='card-head'><span class='ico'>🌐</span>Nginx</div>"
        . "<div class='state " (ServerStarted ? "" : "offline") "'>" nginxStatus "</div></div>`n"
        . "<div class='card'><div class='card-head'><span class='ico'>⚙️</span>" phpStatus "</div>"
        . "<div class='state " (ServerStarted ? "" : "offline") "'>" (ServerStarted ? L("FastCGI пул активний", "FastCGI pool active") : L("Зупинено", "Stopped")) "</div></div>`n"
        . "<div class='card'><div class='card-head'><span class='ico'>🗄️</span>MariaDB</div>"
        . "<div class='state " (ServerStarted ? "" : "offline") "'>" mysqlStatus "</div></div>`n"
        . "</div>`n"
        . "<div class='quick'>`n"
        . "<a href='/phpmyadmin/'>🗄 phpMyAdmin</a>`n"
        . "<a href='http://localhost" portSuffix "/'>⌂ " L("Головна", "Home") "</a>`n"
        . "</div>`n"
        . "<section class='section'><h2 class='section-title'>" sitesTitle "</h2>`n"
        . "<div class='sites'>" siteHtml "</div></section>`n"
        . "<section class='section'><h2 class='section-title'>" contentTitle "</h2>`n"
        . "<div class='content'>" remoteContent "</div></section>`n"
        . "</main>`n"
        . "<footer>UAServer Free " AppVersion " · " L("Портативний локальний сервер", "Portable local server") "</footer>`n"
        . "</body></html>"

    WriteTextFile(pagePath, html)
}

; ============================================================
; ЯРЛИК НА РОБОЧИЙ СТІЛ
; ============================================================

IsRemovableDrive() {
    global BaseDir
    drive := SubStr(BaseDir, 1, 2)
    try {
        return DriveGetType(drive) = "Removable"
    } catch {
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
                "UAServer Free",
                L("Ярлик UAServer створено на робочому столі.", "Desktop shortcut created."),
                1
            )
        }
    } catch {
    }
}

; ============================================================
; КЕРУВАННЯ PHP-CGI WORKERS (ШВИДКІСТЬ + ЗАХИСТ ВІД 502)
; ============================================================

StartPhpWorkerOnPort(port) {
    global PhpExe, PhpIni, PhpDir

    EnvSet("PHP_FCGI_MAX_REQUESTS", "10000")
    phpCommand := '"' PhpExe '" -b 127.0.0.1:' port ' -c "' PhpIni '"'
    pid := 0
    Run(phpCommand, PhpDir, "Hide", &pid)
    return pid
}

WatchProcesses(*) {
    global ServerStarted, IsStopping, PhpWorkers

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
; ЗАПУСК СЕРВЕРА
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

StartServer(*) {
    global NginxExe, PhpExe, MysqlExe
    global NginxDir, PhpDir, MysqlDir, PhpMyAdminDir
    global NginxConf, PhpIni, MysqlIni
    global NginxPID, PhpWorkers, MysqlPID
    global ServerStarted, BaseDir, LogsDir
    global CurPort, MysqlPort, DefaultHttpPort, DefaultMysqlPort

    if !StopServer()
        return

    UpdatePaths()
    CreateDirs()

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
        WriteStartupLog("=== Start requested. BaseDir=" BaseDir " ===")

        ; Перевіряємо та резервуємо вільні порти на поточному ПК
        ResolveRuntimePorts()
        WriteStartupLog("Resolved ports: HTTP=" CurPort ", PHP=" PhpPort ", MariaDB=" MysqlPort)

        ; Прибираємо залишені попереднім збоєм ib*.tmp та старий mysqld.pid
        CleanupStaleTempFiles()

        ; Оновлюємо конфіги для поточного розташування ДО ініціалізації/запуску
        WritePhpConfig()
        WriteStartupLog("PHP configuration ready: " PhpIni)

        WriteMysqlConfig()
        EnsureMysqlData()
        WriteStartupLog("MariaDB configuration ready: " MysqlIni)

        EnsurePhpMyAdminConfig()
        WriteNginxConfig()
        WriteStartupLog("Nginx configuration ready: " NginxConf)

        BuildStartPage(false)

        ; Тестуємо Nginx з відносним -p . та WorkingDir = NginxDir
        testCommand := '"' NginxExe '" -t -p . -c conf/nginx.conf'
        testResult := RunWait(testCommand, NginxDir, "Hide")

        if testResult != 0 {
            nginxErr := ReadLastLogLine(LogsDir "\nginx_error.log")
            throw Error(
                L("Nginx не пройшов перевірку конфігурації. Код: ", "Nginx configuration test failed. Exit code: ") . testResult
                . (nginxErr != "" ? "`n" nginxErr : "")
                . "`n" L("Перевір logs/nginx_error.log.", "Check logs/nginx_error.log.")
            )
        }
        WriteStartupLog("Nginx config test passed.")

        ; Запускаємо пул PHP FastCGI worker-ів
        for index, worker in PhpWorkers {
            pid := StartPhpWorkerOnPort(worker.port)
            PhpWorkers[index].pid := pid
        }

        Sleep(450)

        activeWorkers := 0
        for worker in PhpWorkers {
            if worker.pid && ProcessExist(worker.pid)
                activeWorkers++
        }

        if activeWorkers = 0 {
            phpErr := ReadLastLogLine(LogsDir "\php_error.log")
            throw Error(
                L("PHP FastCGI не запустився.", "PHP FastCGI failed to start.")
                . (phpErr != "" ? "`n" phpErr : "")
                . "`n" L("Перевір logs/php_error.log.", "Check logs/php_error.log.")
            )
        }
        WriteStartupLog("PHP FastCGI pool started. Workers=" activeWorkers)

        ; Запускаємо MariaDB (з WorkingDir = MysqlDir)
        mysqlCommand := '"' MysqlExe '" --defaults-file=my.ini'
        Run(mysqlCommand, MysqlDir, "Hide", &MysqlPID)

        if !WaitForMysqlReady(30000, MysqlPID) {
            logPath := LogsDir "\mysql_error.log"
            lastMysqlErr := ReadLastLogLine(logPath)
            WriteStartupLog("MariaDB startup failed or timed out. Last error: " lastMysqlErr)

            throw Error(
                L("MariaDB не вдалося запустити або вона не відповідає.", "MariaDB failed to start or is not responding.")
                . (lastMysqlErr != "" ? "`n`n" lastMysqlErr : "")
                . "`n`n" L("Перевір журнал: ", "Check log: ") . logPath
            )
        }

        actualMysqlPID := FindLocalMysqlPID()
        if actualMysqlPID
            MysqlPID := actualMysqlPID
        WriteStartupLog("MariaDB ready. PID=" MysqlPID)

        ; Запускаємо Nginx тільки після повної готовності PHP і MariaDB
        nginxCommand := '"' NginxExe '" -p . -c conf/nginx.conf'
        Run(nginxCommand, NginxDir, "Hide", &NginxPID)

        Sleep(450)

        if !NginxPID || !ProcessExist(NginxPID) {
            nginxList := FindProcessesByDir(["nginx.exe"], NginxDir)
            if nginxList.Length > 0
                NginxPID := nginxList[1].pid
            else {
                nginxErr := ReadLastLogLine(LogsDir "\nginx_error.log")
                throw Error(
                    L("Nginx не запустився.", "Nginx failed to start.")
                    . (nginxErr != "" ? "`n" nginxErr : "")
                    . "`n" L("Перевір logs/nginx_error.log.", "Check logs/nginx_error.log.")
                )
            }
        }
        WriteStartupLog("Nginx started. PID=" NginxPID)

        ServerStarted := true
        SetTimer(WatchProcesses, 2500)

        BuildStartPage(false)
        UpdateMenu()

        SetTimer(RefreshRemoteContentBg, -1500)

        notice := L("Локальний сервер запущено.", "Local server started.")
        if CurPort != DefaultHttpPort || MysqlPort != DefaultMysqlPort {
            notice .= "`n" L(
                "Порти адаптовано: HTTP=" CurPort ", MariaDB=" MysqlPort,
                "Adapted ports: HTTP=" CurPort ", MariaDB=" MysqlPort
            )
        }
        TrayTip("UAServer Free", notice, 2)

    } catch as err {
        ServerStarted := false
        WriteStartupLog("STARTUP ERROR: " err.Message)

        StopServer()
        UpdateMenu()

        MsgBox(
            L("Помилка запуску:`n", "Startup error:`n") . err.Message,
            "UAServer",
            "Iconx"
        )
    }
}

; ============================================================
; ЗУПИНКА СЕРВЕРА (ШТАТНО, БЕЗ ВТРАТИ ДАНИХ MARIADB)
; ============================================================

StopServer(*) {
    global NginxExe, NginxDir, NginxConf, PhpDir
    global MysqlAdminExe, MysqlDir, MysqlPort, MysqlPidFile
    global NginxPID, PhpWorkers, MysqlPID
    global ServerStarted, IsStopping

    if IsStopping
        return true

    IsStopping := true
    SetTimer(WatchProcesses, 0)
    stopFailed := false

    try {
        ; --------------------------------------------------------
        ; 1. NGINX (зупиняємо ТІЛЬКИ якщо реально працює наш процес)
        ; --------------------------------------------------------
        runningNginx := FindProcessesByDir(["nginx.exe"], NginxDir)
        if (NginxPID && ProcessExist(NginxPID)) || runningNginx.Length > 0 {
            if FileExist(NginxExe) && FileExist(NginxConf) {
                try RunWait('"' NginxExe '" -p . -c conf/nginx.conf -s quit', NginxDir, "Hide")
            }

            startedAt := A_TickCount
            while (A_TickCount - startedAt < 5000) {
                stillAlive := (NginxPID && ProcessExist(NginxPID)) || (FindProcessesByDir(["nginx.exe"], NginxDir).Length > 0)
                if !stillAlive
                    break
                Sleep(150)
            }

            for proc in FindProcessesByDir(["nginx.exe"], NginxDir) {
                try ProcessClose(proc.pid)
            }
        }
        NginxPID := 0

        ; --------------------------------------------------------
        ; 2. PHP FASTCGI WORKERS (усі екземпляри з нашої папки)
        ; --------------------------------------------------------
        for worker in PhpWorkers {
            if worker.pid && ProcessExist(worker.pid)
                try ProcessClose(worker.pid)
        }
        for proc in FindProcessesByDir(["php-cgi.exe"], PhpDir) {
            try ProcessClose(proc.pid)
        }
        PhpWorkers := []

        ; --------------------------------------------------------
        ; 3. MYSQL / MARIADB (штатний shutdown з очікуванням для флешки)
        ; --------------------------------------------------------
        localPID := FindLocalMysqlPID()

        if localPID {
            MysqlPID := localPID

            if !FileExist(MysqlAdminExe) {
                stopFailed := true
            } else {
                mysqlStopCommand := '"' MysqlAdminExe '" --no-defaults --protocol=tcp --connect-timeout=5'
                    . ' -u root -h 127.0.0.1 -P ' MysqlPort
                    . ' shutdown'

                try RunWait(mysqlStopCommand, MysqlDir, "Hide")

                ; На повільних USB-флешках скидання буферів InnoDB може тривати до 25-30 сек.
                startedAt := A_TickCount
                while ProcessExist(localPID) && (A_TickCount - startedAt < 30000)
                    Sleep(200)

                if ProcessExist(localPID) {
                    stopFailed := true
                } else {
                    MysqlPID := 0
                    if FileExist(MysqlPidFile)
                        try FileDelete(MysqlPidFile)
                }
            }
        } else {
            MysqlPID := 0
            if FileExist(MysqlPidFile)
                try FileDelete(MysqlPidFile)
        }

        ServerStarted := false
        WriteStartupLog("Stop completed. MariaDB PID=" MysqlPID ", stopFailed=" stopFailed)

    } finally {
        IsStopping := false
    }

    if stopFailed {
        MsgBox(
            L(
                "Не вдалося штатно зупинити MariaDB (можливо, змінено пароль root або процес ще записує дані)."
                . "`n`nНовий процес не запускатиметься, щоб не пошкодити бази даних."
                . "`n`nПеревір logs/mysql_error.log.",
                "MariaDB could not be stopped cleanly (root password may have changed or flush is still in progress)."
                . "`n`nA new process will not be started to protect your databases."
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
; ВІДКРИТИ САЙТ
; ============================================================

OpenSite(folder) {
    global CurPort

    portSuffix := CurPort = 80 ? "" : ":" CurPort
    Run("http://localhost" portSuffix "/" UriEncodePath(folder) "/")
}

CreateSiteHandler(folder) {
    return (*) => OpenSite(folder)
}

; ============================================================
; МЕНЮ САЙТІВ
; ============================================================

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

; ============================================================
; ГОЛОВНЕ МЕНЮ
; ============================================================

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
        StartServer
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

    tray.Add()

    tray.Add(L("ℹ Про програму", "ℹ About"), ShowAbout)
    tray.Add(L("❌ Вийти", "❌ Exit"), ExitUAServer)
}

; ============================================================
; ПРО ПРОГРАМУ
; ============================================================

ShowAbout(*) {
    global AppVersion, CurPort, MysqlPort

    MsgBox(
        "UAServer Free " AppVersion
        . "`n`n"
        . L(
            "Портативний локальний сервер."
            . "`nNginx + PHP FastCGI Pool + MariaDB + phpMyAdmin."
            . "`nHTTP порт: " CurPort " | MariaDB порт: " MysqlPort,
            "Portable local server."
            . "`nNginx + PHP FastCGI Pool + MariaDB + phpMyAdmin."
            . "`nHTTP port: " CurPort " | MariaDB port: " MysqlPort
        ),
        "UAServer Free",
        "Iconi"
    )
}

; ============================================================
; ПЕРЕВІРКА ОНОВЛЕНЬ GITHUB
; ============================================================

CheckForUpdates(*) {
    global AppVersion

    apiUrl := "https://api.github.com/repos/portallcomua/uaserver/releases/latest"
    releaseUrl := "https://github.com/portallcomua/uaserver/releases/latest"

    try {
        request := ComObject("WinHttp.WinHttpRequest.5.1")

        request.SetTimeouts(1500, 1500, 2500, 2500)
        request.Open("GET", apiUrl, false)

        request.SetRequestHeader("User-Agent", "UAServer-Free")
        request.SetRequestHeader("Accept", "application/vnd.github+json")

        request.Send()

        if request.Status != 200
            return

        responseText := request.ResponseText

        if !RegExMatch(responseText, '"tag_name"\s*:\s*"([^"]+)"', &match)
            return

        latestVersion := match[1]

        latestNormalized := RegExReplace(latestVersion, "^v", "")
        currentNormalized := RegExReplace(AppVersion, "^v", "")

        if VerCompare(latestNormalized, currentNormalized) > 0 {
            answer := MsgBox(
                L(
                    "Доступна нова версія: " latestVersion
                    . "`nВстановлена версія: " AppVersion
                    . "`n`nВідкрити сторінку релізу GitHub?"
                    . "`nОновлення поки встановлюється вручну.",
                    "New version available: " latestVersion
                    . "`nInstalled version: " AppVersion
                    . "`n`nOpen GitHub release page?"
                    . "`nUpdates must currently be installed manually."
                ),
                "UAServer Free",
                "YesNo Iconi"
            )

            if answer = "Yes"
                Run(releaseUrl)
        }
    } catch {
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
CreateDirs()
CreateDesktopShortcut(false)

iconPath := BaseDir "\logo.ico"

if FileExist(iconPath)
    TraySetIcon(iconPath)

UpdateMenu()

StartServer()

if ServerStarted {
    portSuffix := CurPort = 80 ? "" : ":" CurPort
    Run("http://localhost" portSuffix "/")
}

SetTimer(CheckForUpdates, -5000)
