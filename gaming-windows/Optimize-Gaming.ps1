#Requires -RunAsAdministrator
<#
.SYNOPSIS
    GameOS: настройка уже установленной Windows 10/11 под Rust и CS2.

.DESCRIPTION
    Удаляет лишние приложения, отключает телеметрию и фоновые службы,
    включает игровую схему питания и настройки ввода/сети/графики.
    Не трогает то, что нужно Steam, Easy Anti-Cheat (Rust), VAC (CS2)
    и FACEIT: подпись драйверов, WMI, CryptSvc, брандмауэр, Центр обновления
    (переводится в ручной режим, а не удаляется), VC++/DirectX/.NET.

    Перед изменениями создаётся точка восстановления и резервная копия
    состояния служб (C:\GameOS\backup), откат: Restore-Defaults.ps1.

.PARAMETER Unattended
    Без вопросов и без перезагрузки в конце (для запуска из autounattend.xml).

.PARAMETER RemoveEdge
    Удалить Microsoft Edge (WebView2 остаётся). По умолчанию Edge не трогается.

.PARAMETER DisableDefender
    Отключить защиту в реальном времени Microsoft Defender через политику.
    Даёт немного меньше фоновой нагрузки, но снижает защиту. По умолчанию выкл.
    На Windows 11 сначала вручную выключите «Защиту от подделки» (Tamper Protection).

.PARAMETER DisableVBS
    Отключить VBS/HVCI (изоляция ядра). +FPS на многих CPU. По умолчанию выкл.
    Если играете на FACEIT или Valorant — проверьте их текущие требования.
#>
[CmdletBinding()]
param(
    [switch]$Unattended,
    [switch]$RemoveEdge,
    [switch]$DisableDefender,
    [switch]$DisableVBS
)

$ErrorActionPreference = 'Continue'
$Root    = 'C:\GameOS'
$Backup  = Join-Path $Root 'backup'
$LogFile = Join-Path $Root 'optimize.log'
New-Item -ItemType Directory -Force -Path $Backup | Out-Null
Start-Transcript -Path $LogFile -Append | Out-Null

function Step($text) { Write-Host "`n=== $text ===" -ForegroundColor Cyan }

function Set-Reg {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

# Для HKCU-настроек: применяем и к текущему пользователю, и к профилю по умолчанию
# (чтобы новые пользователи сразу получали те же настройки).
function Set-UserReg {
    param([string]$SubPath, [string]$Name, $Value, [string]$Type = 'DWord')
    Set-Reg "HKCU:\$SubPath" $Name $Value $Type
    if (Test-Path 'Registry::HKEY_USERS\GameOS_Default') {
        Set-Reg "Registry::HKEY_USERS\GameOS_Default\$SubPath" $Name $Value $Type
    }
}

# ---------------------------------------------------------------------------
Step 'Точка восстановления и резервная копия'
try {
    Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
    Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' 'SystemRestorePointCreationFrequency' 0
    Checkpoint-Computer -Description 'GameOS before optimize' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
    Write-Host 'Точка восстановления создана.'
} catch { Write-Warning "Точку восстановления создать не удалось: $_" }

$svcBackup = Join-Path $Backup 'services.csv'
if (-not (Test-Path $svcBackup)) {
    Get-CimInstance Win32_Service | Select-Object Name, StartMode |
        Export-Csv -Path $svcBackup -NoTypeInformation -Encoding UTF8
}
$schemeBackup = Join-Path $Backup 'powerscheme.txt'
if (-not (Test-Path $schemeBackup)) {
    (powercfg /getactivescheme) -replace '.*GUID: ([0-9a-f-]+).*', '$1' | Set-Content $schemeBackup
}

reg load 'HKU\GameOS_Default' "$env:SystemDrive\Users\Default\NTUSER.DAT" 2>$null | Out-Null

# ---------------------------------------------------------------------------
Step 'Удаление предустановленных приложений'
# Оставляем всё, без чего ломаются Steam, оверлеи, драйверы и сама система.
$keepApps = @(
    'Microsoft.VCLibs*', 'Microsoft.UI.Xaml*', 'Microsoft.NET.Native*', 'Microsoft.WindowsAppRuntime*',
    'Microsoft.DesktopAppInstaller', 'Microsoft.WindowsStore', 'Microsoft.StorePurchaseApp',
    'Microsoft.SecHealthUI', 'Microsoft.WindowsNotepad', 'Microsoft.WindowsTerminal',
    'Microsoft.WindowsCalculator', 'Microsoft.Paint', 'Microsoft.Windows.Photos',
    'Microsoft.HEIFImageExtension', 'Microsoft.WebpImageExtension', 'Microsoft.VP9VideoExtensions',
    'Microsoft.AV1VideoExtension', 'Microsoft.HEVCVideoExtension', 'Microsoft.RawImageExtension',
    'Microsoft.ScreenSketch', 'Microsoft.WindowsCamera',
    'NVIDIACorp.*', 'AdvancedMicroDevicesInc*', 'AppUp.IntelGraphicsExperience', 'RealtekSemiconductorCorp.*'
)
$removeApps = @(
    'Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.BingSearch', 'Microsoft.GetHelp',
    'Microsoft.Getstarted', 'Microsoft.MicrosoftOfficeHub', 'Microsoft.MicrosoftSolitaireCollection',
    'Microsoft.MicrosoftStickyNotes', 'Microsoft.People', 'Microsoft.PowerAutomateDesktop',
    'Microsoft.Todos', 'Microsoft.WindowsAlarms', 'Microsoft.WindowsFeedbackHub', 'Microsoft.WindowsMaps',
    'Microsoft.WindowsSoundRecorder', 'Microsoft.YourPhone', 'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo',
    'Microsoft.549981C3F5F10', 'Microsoft.MixedReality.Portal', 'Microsoft.SkypeApp', 'Microsoft.Office.OneNote',
    'Microsoft.OutlookForWindows', 'Microsoft.Windows.DevHome', 'Microsoft.Copilot', 'Microsoft.Windows.Ai.Copilot.Provider',
    'MicrosoftCorporationII.QuickAssist', 'MicrosoftCorporationII.MicrosoftFamily', 'MicrosoftTeams', 'MSTeams',
    'Clipchamp.Clipchamp', 'Microsoft.WindowsCommunicationsApps', 'Microsoft.MicrosoftJournal',
    'Microsoft.Xbox.TCUI', 'Microsoft.XboxApp', 'Microsoft.GamingApp', 'Microsoft.XboxGameOverlay',
    'Microsoft.XboxGamingOverlay', 'Microsoft.XboxIdentityProvider', 'Microsoft.XboxSpeechToTextOverlay',
    'Microsoft.GamingServices', 'Microsoft.Wallet', 'Microsoft.Messaging', 'Microsoft.OneConnect',
    'Microsoft.Print3D', 'Microsoft.3DBuilder', 'Microsoft.Microsoft3DViewer', 'Microsoft.MSPaint',
    '*CandyCrush*', '*Disney*', '*Spotify*', '*TikTok*', '*Instagram*', '*Facebook*', '*Twitter*',
    '*LinkedIn*', '*Netflix*', '*king.com*', '*Duolingo*', '*PicsArt*', '*Amazon*'
)
function Test-Keep($name) { foreach ($k in $keepApps) { if ($name -like $k) { return $true } }; $false }

foreach ($pattern in $removeApps) {
    Get-AppxPackage -AllUsers -Name $pattern -ErrorAction SilentlyContinue |
        Where-Object { -not (Test-Keep $_.Name) -and -not $_.NonRemovable } |
        ForEach-Object {
            Write-Host "  - $($_.Name)"
            Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction SilentlyContinue
        }
    Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -like $pattern -and -not (Test-Keep $_.DisplayName) } |
        ForEach-Object { Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction SilentlyContinue | Out-Null }
}

# OneDrive
Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force
foreach ($od in "$env:SystemRoot\System32\OneDriveSetup.exe", "$env:SystemRoot\SysWOW64\OneDriveSetup.exe") {
    if (Test-Path $od) { Start-Process $od '/uninstall' -Wait -ErrorAction SilentlyContinue }
}
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' 1
if (Test-Path 'Registry::HKEY_USERS\GameOS_Default') {
    Remove-ItemProperty 'Registry::HKEY_USERS\GameOS_Default\Software\Microsoft\Windows\CurrentVersion\Run' 'OneDriveSetup' -ErrorAction SilentlyContinue
}

if ($RemoveEdge) {
    Step 'Удаление Microsoft Edge (WebView2 остаётся)'
    $setup = Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\*\Installer\setup.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($setup) {
        Set-Reg 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdateDev' 'AllowUninstall' 1
        Start-Process $setup.FullName '--uninstall --system-level --force-uninstall --verbose-logging' -Wait
    } else { Write-Host 'Edge не найден.' }
}

# ---------------------------------------------------------------------------
Step 'Телеметрия, реклама, Copilot/Recall, веб-поиск в Пуске'
$p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows'
Set-Reg "$p\DataCollection" 'AllowTelemetry' 0
Set-Reg "$p\DataCollection" 'DoNotShowFeedbackNotifications' 1
Set-Reg "$p\CloudContent" 'DisableWindowsConsumerFeatures' 1
Set-Reg "$p\CloudContent" 'DisableSoftLanding' 1
Set-Reg "$p\CloudContent" 'DisableCloudOptimizedContent' 1
Set-Reg "$p\AdvertisingInfo" 'DisabledByGroupPolicy' 1
Set-Reg "$p\System" 'EnableActivityFeed' 0
Set-Reg "$p\System" 'PublishUserActivities' 0
Set-Reg "$p\System" 'UploadUserActivities' 0
Set-Reg "$p\Windows Search" 'AllowCortana' 0
Set-Reg "$p\Windows Search" 'DisableWebSearch' 1
Set-Reg "$p\Windows Search" 'ConnectedSearchUseWeb' 0
Set-Reg "$p\WindowsCopilot" 'TurnOffWindowsCopilot' 1
Set-Reg "$p\WindowsAI" 'DisableAIDataAnalysis' 1          # Recall
Set-Reg "$p\WindowsAI" 'AllowRecallEnablement' 0
Set-Reg "$p\AppCompat" 'DisableInventory' 1
Set-Reg "$p\AppCompat" 'AITEnable' 0
Set-Reg "$p\Dsh" 'AllowNewsAndInterests' 0                # виджеты
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\SQMClient\Windows' 'CEIPEnable' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Config' 'DODownloadMode' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0

$cdm = 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
foreach ($n in 'ContentDeliveryAllowed','OemPreInstalledAppsEnabled','PreInstalledAppsEnabled','PreInstalledAppsEverEnabled',
               'SilentInstalledAppsEnabled','SystemPaneSuggestionsEnabled','SoftLandingEnabled','SubscribedContentEnabled',
               'SubscribedContent-338388Enabled','SubscribedContent-338389Enabled','SubscribedContent-353694Enabled',
               'SubscribedContent-353696Enabled','SubscribedContent-310093Enabled','RotatingLockScreenOverlayEnabled') {
    Set-UserReg $cdm $n 0
}
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\Search' 'BingSearchEnabled' 0
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarDa' 0   # виджеты
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ShowCopilotButton' 0
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Start_TrackProgs' 0
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'HideFileExt' 0
Set-UserReg 'Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0
Set-UserReg 'Software\Microsoft\InputPersonalization' 'RestrictImplicitTextCollection' 1
Set-UserReg 'Software\Microsoft\InputPersonalization' 'RestrictImplicitInkCollection' 1
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 1

# Задачи планировщика, которые собирают данные и будят диск/CPU во время игры
$tasks = @(
    '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
    '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
    '\Microsoft\Windows\Application Experience\StartupAppTask',
    '\Microsoft\Windows\Application Experience\PcaPatchDbTask',
    '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
    '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
    '\Microsoft\Windows\Autochk\Proxy',
    '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
    '\Microsoft\Windows\Feedback\Siuf\DmClient',
    '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload',
    '\Microsoft\Windows\Windows Error Reporting\QueueReporting',
    '\Microsoft\Windows\Maps\MapsUpdateTask',
    '\Microsoft\Windows\Maps\MapsToastTask',
    '\Microsoft\Windows\CloudExperienceHost\CreateObjectTask',
    '\Microsoft\Windows\Maintenance\WinSAT',
    '\Microsoft\XblGameSave\XblGameSaveTask'
)
foreach ($t in $tasks) {
    $path = (Split-Path $t -Parent) + '\'
    $name = Split-Path $t -Leaf
    Disable-ScheduledTask -TaskPath $path -TaskName $name -ErrorAction SilentlyContinue | Out-Null
}

# ---------------------------------------------------------------------------
Step 'Службы'
# Только то, что точно не нужно игровому ПК. НЕ трогаем: EasyAntiCheat*, BEService,
# Winmgmt, CryptSvc, mpssvc (брандмауэр), BFE, Dhcp, Dnscache, nsi, AudioSrv,
# AudioEndpointBuilder, Themes, Steam Client Service, wuauserv (ниже → Manual).
$disable = @(
    'DiagTrack',            # телеметрия
    'dmwappushservice',     # WAP push для телеметрии
    'diagsvc', 'DPS', 'WdiServiceHost', 'WdiSystemHost', # диагностика
    'WerSvc',               # отчёты об ошибках
    'MapsBroker',           # карты
    'lfsvc',                # геолокация
    'RetailDemo',
    'Fax',
    'PhoneSvc',
    'RemoteRegistry',
    'WMPNetworkSvc',
    'XblAuthManager', 'XblGameSave', 'XboxNetApiSvc', 'XboxGipSvc',
    'WSearch',              # индексатор поиска — фоновая нагрузка на диск
    'SysMain',              # SuperFetch — на SSD не нужен, даёт фоновые пики
    'PcaSvc',               # помощник совместимости программ
    'TrkWks',               # клиент отслеживания изменившихся связей
    'wisvc',                # Windows Insider
    'SEMgrSvc',             # платежи/NFC
    'TabletInputService'    # на ПК без сенсорного экрана; на ноутбуках с тачем уберите эту строку
)
$manual = @(
    'Spooler',              # печать — включится, когда понадобится
    'BITS', 'DoSvc', 'UsoSvc', 'wuauserv', # обновления — вручную, но работают
    'edgeupdate', 'edgeupdatem',
    'bthserv',              # Bluetooth — запускается по требованию
    'iphlpsvc',             # IPv6-туннели
    'SSDPSRV', 'upnphost',
    'WbioSrvc',             # биометрия
    'StorSvc', 'InstallService'
)
foreach ($s in $disable) {
    if (Get-Service $s -ErrorAction SilentlyContinue) {
        Stop-Service $s -Force -ErrorAction SilentlyContinue
        Set-Service $s -StartupType Disabled -ErrorAction SilentlyContinue
        Write-Host "  Disabled: $s"
    }
}
foreach ($s in $manual) {
    if (Get-Service $s -ErrorAction SilentlyContinue) {
        Set-Service $s -StartupType Manual -ErrorAction SilentlyContinue
        Write-Host "  Manual:   $s"
    }
}

# Центр обновления: не удаляем (нужен для драйверов и патчей, которые требуют античиты),
# но без автоперезагрузок и без «драйверов поверх ваших».
$wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
Set-Reg "$wu\AU" 'NoAutoUpdate' 0
Set-Reg "$wu\AU" 'AUOptions' 2                     # уведомлять перед загрузкой
Set-Reg "$wu\AU" 'NoAutoRebootWithLoggedOnUsers' 1
Set-Reg $wu 'ExcludeWUDriversInQualityUpdate' 1    # GPU-драйвер ставите сами
Set-Reg $wu 'SetActiveHours' 1
Set-Reg $wu 'ActiveHoursStart' 8
Set-Reg $wu 'ActiveHoursEnd' 2

# ---------------------------------------------------------------------------
Step 'Электропитание'
$ultimate = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
$out = powercfg -duplicatescheme $ultimate 2>$null
$guid = if ($out -match '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})') { $Matches[1] } else { 'SCHEME_MIN' }
powercfg -changename $guid 'GameOS Ultimate' 'Rust / CS2' 2>$null | Out-Null
powercfg -setactive $guid
powercfg -h off                                     # гибернация и «быстрый запуск» выкл.
powercfg -setacvalueindex scheme_current sub_usb 2a737441-1930-4402-8d77-b2bebba308a3 0   # USB selective suspend выкл.
powercfg -setacvalueindex scheme_current 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 0 # PCIe ASPM выкл.
powercfg -setacvalueindex scheme_current sub_processor PROCTHROTTLEMIN 100
powercfg -setacvalueindex scheme_current sub_processor IDLEDISABLE 0
powercfg -change monitor-timeout-ac 30
powercfg -change standby-timeout-ac 0
powercfg -setactive scheme_current
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' 'PowerThrottlingOff' 1

# ---------------------------------------------------------------------------
Step 'Игровые настройки Windows'
# Game Mode ВКЛ (на современных сборках помогает), Game DVR / фоновая запись ВЫКЛ.
Set-UserReg 'Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
Set-UserReg 'Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
Set-UserReg 'Software\Microsoft\GameBar' 'UseNexusForGameBarEnabled' 0
Set-UserReg 'Software\Microsoft\GameBar' 'ShowStartupPanel' 0
Set-UserReg 'System\GameConfigStore' 'GameDVR_Enabled' 0
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0
Set-UserReg 'Software\Microsoft\DirectX\UserGpuPreferences' 'DirectXUserGlobalSettings' 'SwapEffectUpgradeEnable=1;VRROptimizeEnable=0;' 'String'

# Аппаратное планирование GPU (HAGS) — нужно для DLSS Frame Generation / Reflex
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2

# Планировщик мультимедиа: приоритет играм, без резервирования CPU под фон
$mm = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
Set-Reg $mm 'SystemResponsiveness' 10
Set-Reg $mm 'NetworkThrottlingIndex' 0xffffffff
Set-Reg "$mm\Tasks\Games" 'GPU Priority' 8
Set-Reg "$mm\Tasks\Games" 'Priority' 6
Set-Reg "$mm\Tasks\Games" 'Scheduling Category' 'High' 'String'
Set-Reg "$mm\Tasks\Games" 'SFIO Priority' 'High' 'String'
# Короткие кванты с приоритетом активного окна
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation' 0x26

# Мышь: без «повышенной точности указателя» (сырая 1:1, важно для CS2 и Rust)
Set-UserReg 'Control Panel\Mouse' 'MouseSpeed' '0' 'String'
Set-UserReg 'Control Panel\Mouse' 'MouseThreshold1' '0' 'String'
Set-UserReg 'Control Panel\Mouse' 'MouseThreshold2' '0' 'String'
# Отключить залипание клавиш по Shift x5 (выкидывает из игры)
Set-UserReg 'Control Panel\Accessibility\StickyKeys' 'Flags' '506' 'String'
Set-UserReg 'Control Panel\Accessibility\ToggleKeys' 'Flags' '58' 'String'
Set-UserReg 'Control Panel\Accessibility\Keyboard Response' 'Flags' '122' 'String'

# Визуальные эффекты — минимум, но со сглаживанием шрифтов
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' 3
Set-UserReg 'Control Panel\Desktop' 'UserPreferencesMask' ([byte[]](0x90,0x12,0x03,0x80,0x10,0x00,0x00,0x00)) 'Binary'
Set-UserReg 'Control Panel\Desktop' 'MenuShowDelay' '0' 'String'
Set-UserReg 'Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' 'String'
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0
Set-UserReg 'Software\Microsoft\Windows\DWM' 'EnableAeroPeek' 0
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 0

# Уведомления: не беспокоить во время игры
Set-UserReg 'Software\Microsoft\Windows\CurrentVersion\PushNotifications' 'ToastEnabled' 0

# ---------------------------------------------------------------------------
Step 'Профили Rust и CS2'
# Высокий приоритет CPU и I/O через IFEO — Windows применяет его при каждом запуске.
# Это штатный механизм Windows, античиты (EAC/VAC) на него не реагируют.
$ifeo = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
foreach ($exe in 'RustClient.exe', 'cs2.exe') {
    Set-Reg "$ifeo\$exe\PerfOptions" 'CpuPriorityClass' 3   # High
    Set-Reg "$ifeo\$exe\PerfOptions" 'IoPriority' 3         # High
}

# Найти игры в библиотеках Steam и выставить: высокая производительность GPU,
# флаг HIGHDPIAWARE (правильный масштаб). Оптимизацию во весь экран НЕ выключаем:
# в DX11 flip-model она даёт меньшую задержку, чем «эксклюзивный» режим.
$libs = @()
$steamPath = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
if (-not $steamPath) { $steamPath = "${env:ProgramFiles(x86)}\Steam" }
$vdf = Join-Path $steamPath 'steamapps\libraryfolders.vdf'
if (Test-Path $vdf) {
    $libs = Select-String -Path $vdf -Pattern '"path"\s+"([^"]+)"' | ForEach-Object { $_.Matches[0].Groups[1].Value -replace '\\\\', '\' }
}
$libs += $steamPath
$gameExes = foreach ($lib in ($libs | Select-Object -Unique)) {
    Join-Path $lib 'steamapps\common\Rust\RustClient.exe'
    Join-Path $lib 'steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe'
}
foreach ($exe in $gameExes) {
    if (Test-Path $exe) {
        Set-UserReg 'Software\Microsoft\DirectX\UserGpuPreferences' $exe 'GpuPreference=2;' 'String'
        Set-UserReg 'Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers' $exe '~ HIGHDPIAWARE' 'String'
        Write-Host "  Настроено: $exe"
    }
}
if (-not ($gameExes | Where-Object { Test-Path $_ })) {
    Write-Host '  Игры пока не установлены. После установки запустите этот скрипт ещё раз —'
    Write-Host '  он найдёт RustClient.exe и cs2.exe в библиотеках Steam.'
}

# ---------------------------------------------------------------------------
Step 'Сеть'
# Отключаем алгоритм Нейгла на всех интерфейсах — меньше задержка мелких пакетов.
Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces' | ForEach-Object {
    Set-Reg $_.PSPath 'TcpAckFrequency' 1
    Set-Reg $_.PSPath 'TCPNoDelay' 1
}
netsh int tcp set global autotuninglevel=normal | Out-Null
netsh int tcp set global rss=enabled | Out-Null
netsh int tcp set global ecncapability=disabled | Out-Null
netsh int tcp set global timestamps=disabled | Out-Null
# Энергосбережение сетевых адаптеров выкл. (Green Ethernet / EEE / Interrupt Moderation остаются по драйверу)
Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object {
    Disable-NetAdapterPowerManagement -Name $_.Name -NoRestart -ErrorAction SilentlyContinue
    foreach ($prop in 'Energy Efficient Ethernet', 'Green Ethernet', 'Power Saving Mode', 'Advanced EEE') {
        Set-NetAdapterAdvancedProperty -Name $_.Name -DisplayName $prop -DisplayValue 'Disabled' -NoRestart -ErrorAction SilentlyContinue
    }
}

# ---------------------------------------------------------------------------
Step 'Прочее'
# Отключить таймер-тики «динамического тика» не трогаем (bcdedit-твики HPET/useplatformclock
# на современных системах чаще вредят). Только отключаем автоматическое обслуживание во время игры:
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\Maintenance' 'MaintenanceDisabled' 1
# Кэш в памяти для иконок/эскизов на сетевых дисках — выкл.
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer' 'DisableThumbsDBOnNetworkFolders' 1
# Резервное хранилище (7 ГБ под обновления) — выкл.
DISM /Online /Set-ReservedStorageState /State:Disabled /Quiet 2>$null | Out-Null
# Последний доступ к файлам — не записывать (меньше записей на диск)
fsutil behavior set disablelastaccess 1 | Out-Null

if ($DisableDefender) {
    Step 'Microsoft Defender: реальное время ВЫКЛ'
    Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction SilentlyContinue
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection' 'DisableRealtimeMonitoring' 1
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet' 'SpynetReporting' 0
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet' 'SubmitSamplesConsent' 2
} else {
    # Компромисс: Defender работает, но не сканирует папки с играми.
    foreach ($lib in ($libs | Select-Object -Unique)) {
        $common = Join-Path $lib 'steamapps\common'
        if (Test-Path $common) { Add-MpPreference -ExclusionPath $common -ErrorAction SilentlyContinue }
    }
    Add-MpPreference -ExclusionProcess 'RustClient.exe', 'cs2.exe' -ErrorAction SilentlyContinue
}

if ($DisableVBS) {
    Step 'VBS/HVCI ВЫКЛ'
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard' 'EnableVirtualizationBasedSecurity' 0
    Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled' 0
    bcdedit /set hypervisorlaunchtype off | Out-Null
}

[gc]::Collect(); [gc]::WaitForPendingFinalizers()
reg unload 'HKU\GameOS_Default' 2>$null | Out-Null
Stop-Transcript | Out-Null

Write-Host "`nГотово. Лог: $LogFile" -ForegroundColor Green
Write-Host 'Дальше: поставьте драйвер видеокарты с сайта NVIDIA/AMD/Intel, Steam, затем запустите этот скрипт ещё раз.'
if (-not $Unattended) {
    $a = Read-Host 'Перезагрузить сейчас? (y/n)'
    if ($a -match '^[yYдД]') { Restart-Computer -Force }
}
