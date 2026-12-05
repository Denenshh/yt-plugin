#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Собирает урезанный установочный ISO «GameOS» (Rust / CS2) из ОФИЦИАЛЬНОГО ISO Windows 10/11.

.DESCRIPTION
    1. Берёт из install.wim/esd одну редакцию (по умолчанию Pro).
    2. Офлайн удаляет лишние приложения, компоненты и функции (DISM).
    3. Вшивает твики в реестр образа (телеметрия, реклама, обход TPM/SecureBoot/RAM/онлайн-аккаунта).
    4. Кладёт autounattend.xml и Optimize-Gaming.ps1 — после установки скрипт запускается сам.
    5. Сжимает образ и собирает загрузочный ISO (oscdimg из Windows ADK).

    Запускать на Windows 10/11 из PowerShell от администратора.
    Нужно ~25 ГБ свободного места и Windows ADK (только компонент «Deployment Tools»).

.EXAMPLE
    .\Build-ISO.ps1 -SourceIso D:\Win11_24H2_Russian_x64.iso
.EXAMPLE
    .\Build-ISO.ps1 -SourceIso D:\Win11.iso -Edition 'Windows 11 Pro' -WorkDir E:\gameos -RemoveEdge
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$SourceIso,
    [string]$Edition = 'Pro',                  # часть имени редакции: Pro, Home, 'Pro for Workstations'...
    [string]$WorkDir = "$env:SystemDrive\GameOS-build",
    [string]$OutputIso = "$PSScriptRoot\GameOS-RustCS2.iso",
    [switch]$RemoveEdge
)
$ErrorActionPreference = 'Stop'
function Step($t) { Write-Host "`n=== $t ===" -ForegroundColor Cyan }
function Dism-Run { & dism.exe @args; if ($LASTEXITCODE -ne 0) { throw "DISM $($args -join ' ') -> $LASTEXITCODE" } }

# ---------------------------------------------------------------------------
Step 'Проверки'
$oscdimg = @(
    "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe",
    "$env:ProgramFiles\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $oscdimg) {
    throw "Не найден oscdimg.exe. Установите Windows ADK (https://learn.microsoft.com/windows-hardware/get-started/adk-install), компонент 'Deployment Tools'."
}
foreach ($f in 'autounattend.xml', 'Optimize-Gaming.ps1', 'Restore-Defaults.ps1') {
    if (-not (Test-Path "$PSScriptRoot\$f")) { throw "Рядом со скриптом нет $f" }
}
$SourceIso = (Resolve-Path $SourceIso).Path

$isoDir   = Join-Path $WorkDir 'iso'
$mountDir = Join-Path $WorkDir 'mount'
$tmpWim   = Join-Path $WorkDir 'install.wim'
if (Test-Path $WorkDir) {
    & dism.exe /Unmount-Image /MountDir:$mountDir /Discard 2>$null | Out-Null
    & dism.exe /Cleanup-Mountpoints | Out-Null
    Remove-Item $WorkDir -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $isoDir, $mountDir | Out-Null

# ---------------------------------------------------------------------------
Step 'Копирование ISO'
$img = Mount-DiskImage -ImagePath $SourceIso -PassThru
try {
    $drive = ($img | Get-Volume).DriveLetter + ':'
    robocopy "$drive\" $isoDir /E /NFL /NDL /NJH /NJS /R:1 /W:1 | Out-Null
} finally { Dismount-DiskImage -ImagePath $SourceIso | Out-Null }
Get-ChildItem $isoDir -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }

$srcWim = @("$isoDir\sources\install.wim", "$isoDir\sources\install.esd") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $srcWim) { throw 'В ISO нет sources\install.wim / install.esd' }

$images = Get-WindowsImage -ImagePath $srcWim
$images | ForEach-Object { Write-Host ("  [{0}] {1}" -f $_.ImageIndex, $_.ImageName) }
$target = $images | Where-Object { $_.ImageName -match "\b$([regex]::Escape($Edition))$" } | Select-Object -First 1
if (-not $target) { $target = $images | Where-Object { $_.ImageName -like "*$Edition*" } | Select-Object -First 1 }
if (-not $target) { throw "Редакция '$Edition' не найдена" }
Write-Host "Выбрано: [$($target.ImageIndex)] $($target.ImageName)" -ForegroundColor Green

Dism-Run /Export-Image /SourceImageFile:$srcWim /SourceIndex:$($target.ImageIndex) /DestinationImageFile:$tmpWim /Compress:max /CheckIntegrity
Remove-Item $srcWim -Force

Step 'Монтирование образа'
Dism-Run /Mount-Image /ImageFile:$tmpWim /Index:1 /MountDir:$mountDir

try {
    # -----------------------------------------------------------------------
    Step 'Удаление приложений из образа'
    $keep = 'VCLibs|UI\.Xaml|NET\.Native|WindowsAppRuntime|DesktopAppInstaller|WindowsStore|StorePurchaseApp|SecHealthUI|' +
            'WindowsNotepad|WindowsTerminal|WindowsCalculator|Microsoft\.Paint|Windows\.Photos|ImageExtension|VideoExtension|' +
            'ScreenSketch|WindowsCamera'
    Get-AppxProvisionedPackage -Path $mountDir | ForEach-Object {
        if ($_.DisplayName -notmatch $keep) {
            Write-Host "  - $($_.DisplayName)"
            Remove-AppxProvisionedPackage -Path $mountDir -PackageName $_.PackageName | Out-Null
        }
    }

    Step 'Удаление компонентов (capabilities)'
    $capRemove = 'App\.StepsRecorder|App\.Support\.QuickAssist|Browser\.InternetExplorer|Hello\.Face|MathRecognizer|' +
                 'Media\.WindowsMediaPlayer|Microsoft\.Windows\.WordPad|OneCoreUAP\.OneSync|Print\.Fax\.Scan|' +
                 'Microsoft\.Wallpapers\.Extended|Language\.Handwriting|Language\.Speech|Language\.TextToSpeech|' +
                 'Microsoft\.Windows\.PowerShell\.ISE|XPS\.Viewer'
    Get-WindowsCapability -Path $mountDir | Where-Object { $_.State -eq 'Installed' -and $_.Name -match $capRemove } | ForEach-Object {
        Write-Host "  - $($_.Name)"
        Remove-WindowsCapability -Path $mountDir -Name $_.Name -ErrorAction SilentlyContinue | Out-Null
    }

    Step 'Отключение функций Windows'
    foreach ($f in 'Recall', 'WorkFolders-Client', 'Printing-XPSServices-Features', 'MicrosoftWindowsPowerShellV2Root',
                   'MicrosoftWindowsPowerShellV2', 'SMB1Protocol', 'Internet-Explorer-Optional-amd64', 'MediaPlayback') {
        Disable-WindowsOptionalFeature -Path $mountDir -FeatureName $f -ErrorAction SilentlyContinue | Out-Null
    }
    # .NET 3.5 нужен некоторым старым лаунчерам/античитам — включаем из ISO сразу
    if (Test-Path "$isoDir\sources\sxs") {
        Enable-WindowsOptionalFeature -Path $mountDir -FeatureName NetFx3 -All -Source "$isoDir\sources\sxs" -LimitAccess -ErrorAction SilentlyContinue | Out-Null
    }

    # OneDrive и Edge-установщики в образе
    foreach ($f in "$mountDir\Windows\System32\OneDriveSetup.exe", "$mountDir\Windows\SysWOW64\OneDriveSetup.exe") {
        if (Test-Path $f) { takeown /f $f | Out-Null; icacls $f /grant '*S-1-5-32-544:F' | Out-Null; Remove-Item $f -Force }
    }
    if ($RemoveEdge) {
        foreach ($d in "$mountDir\Program Files (x86)\Microsoft\Edge", "$mountDir\Program Files (x86)\Microsoft\EdgeUpdate") {
            if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    # -----------------------------------------------------------------------
    Step 'Твики реестра образа'
    reg load HKLM\GOS_SOFT "$mountDir\Windows\System32\config\SOFTWARE" | Out-Null
    reg load HKLM\GOS_SYS  "$mountDir\Windows\System32\config\SYSTEM"   | Out-Null
    reg load HKLM\GOS_DEF  "$mountDir\Users\Default\NTUSER.DAT"         | Out-Null
    try {
        $tweaks = @(
            # Обход требований Windows 11 (TPM, Secure Boot, ЦП, ОЗУ) при установке поверх/обновлении
            'HKLM\GOS_SYS\Setup\LabConfig|BypassTPMCheck|1',
            'HKLM\GOS_SYS\Setup\LabConfig|BypassSecureBootCheck|1',
            'HKLM\GOS_SYS\Setup\LabConfig|BypassRAMCheck|1',
            'HKLM\GOS_SYS\Setup\LabConfig|BypassCPUCheck|1',
            'HKLM\GOS_SYS\Setup\MoSetup|AllowUpgradesWithUnsupportedTPMOrCPU|1',
            # Локальная учётка без интернета
            'HKLM\GOS_SOFT\Microsoft\Windows\CurrentVersion\OOBE|BypassNRO|1',
            # Телеметрия и «рекомендации»
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\DataCollection|AllowTelemetry|0',
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\CloudContent|DisableWindowsConsumerFeatures|1',
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\CloudContent|DisableCloudOptimizedContent|1',
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\WindowsCopilot|TurnOffWindowsCopilot|1',
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\WindowsAI|DisableAIDataAnalysis|1',
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\Dsh|AllowNewsAndInterests|0',
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\OneDrive|DisableFileSyncNGSC|1',
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\GameDVR|AllowGameDVR|0',
            'HKLM\GOS_SOFT\Policies\Microsoft\Windows\WindowsUpdate|ExcludeWUDriversInQualityUpdate|1',
            # Не ставить «рекомендованные» приложения (Candy Crush и т.п.) новым пользователям
            'HKLM\GOS_DEF\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager|ContentDeliveryAllowed|0',
            'HKLM\GOS_DEF\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager|SilentInstalledAppsEnabled|0',
            'HKLM\GOS_DEF\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager|PreInstalledAppsEnabled|0',
            'HKLM\GOS_DEF\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager|OemPreInstalledAppsEnabled|0',
            'HKLM\GOS_DEF\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager|SystemPaneSuggestionsEnabled|0',
            'HKLM\GOS_DEF\System\GameConfigStore|GameDVR_Enabled|0'
        )
        foreach ($t in $tweaks) {
            $k, $n, $v = $t -split '\|'
            reg add $k /v $n /t REG_DWORD /d $v /f | Out-Null
        }
        reg delete 'HKLM\GOS_DEF\Software\Microsoft\Windows\CurrentVersion\Run' /v OneDriveSetup /f 2>$null | Out-Null
        # Не скачивать «Outlook/DevHome» и пр. после установки
        reg delete 'HKLM\GOS_SOFT\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\OutlookUpdate' /f 2>$null | Out-Null
        reg delete 'HKLM\GOS_SOFT\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\DevHomeUpdate' /f 2>$null | Out-Null
    } finally {
        [gc]::Collect(); Start-Sleep 2
        reg unload HKLM\GOS_DEF  | Out-Null
        reg unload HKLM\GOS_SYS  | Out-Null
        reg unload HKLM\GOS_SOFT | Out-Null
    }

    # -----------------------------------------------------------------------
    Step 'Очистка хранилища компонентов'
    & dism.exe /Image:$mountDir /Cleanup-Image /StartComponentCleanup /ResetBase
    if ($LASTEXITCODE -ne 0) { Write-Warning "Cleanup-Image вернул $LASTEXITCODE — продолжаем" }

    Step 'Сохранение образа'
    Dism-Run /Unmount-Image /MountDir:$mountDir /Commit
} catch {
    Write-Warning "Ошибка: $_ — откатываю монтирование"
    & dism.exe /Unmount-Image /MountDir:$mountDir /Discard | Out-Null
    throw
}

Step 'Финальное сжатие'
Dism-Run /Export-Image /SourceImageFile:$tmpWim /SourceIndex:1 /DestinationImageFile:"$isoDir\sources\install.wim" /DestinationName:"GameOS $($target.ImageName)" /Compress:max
Remove-Item $tmpWim -Force

# boot.wim: обход проверок TPM/SecureBoot/RAM в самом установщике (индекс 2 = Windows Setup)
Step 'Обход проверок в установщике (boot.wim)'
$bootWim = "$isoDir\sources\boot.wim"
Dism-Run /Mount-Image /ImageFile:$bootWim /Index:2 /MountDir:$mountDir
try {
    reg load HKLM\GOS_BOOT "$mountDir\Windows\System32\config\SYSTEM" | Out-Null
    foreach ($n in 'BypassTPMCheck', 'BypassSecureBootCheck', 'BypassRAMCheck', 'BypassCPUCheck', 'BypassStorageCheck') {
        reg add 'HKLM\GOS_BOOT\Setup\LabConfig' /v $n /t REG_DWORD /d 1 /f | Out-Null
    }
    [gc]::Collect(); Start-Sleep 2
    reg unload HKLM\GOS_BOOT | Out-Null
    Dism-Run /Unmount-Image /MountDir:$mountDir /Commit
} catch {
    & dism.exe /Unmount-Image /MountDir:$mountDir /Discard | Out-Null
    throw
}

# ---------------------------------------------------------------------------
Step 'Добавление autounattend и скриптов'
Copy-Item "$PSScriptRoot\autounattend.xml" "$isoDir\autounattend.xml" -Force
$oem = "$isoDir\sources\`$OEM`$\`$1\GameOS"          # → C:\GameOS после установки
New-Item -ItemType Directory -Force -Path $oem | Out-Null
Copy-Item "$PSScriptRoot\Optimize-Gaming.ps1", "$PSScriptRoot\Restore-Defaults.ps1" $oem -Force
if (Test-Path "$PSScriptRoot\README.md") { Copy-Item "$PSScriptRoot\README.md" $oem -Force }
Remove-Item "$isoDir\sources\ei.cfg" -ErrorAction SilentlyContinue

Step 'Сборка ISO'
$bootData = "2#p0,e,b`"$isoDir\boot\etfsboot.com`"#pEF,e,b`"$isoDir\efi\microsoft\boot\efisys.bin`""
& $oscdimg -m -o -u2 -udfver102 -lGameOS "-bootdata:$bootData" $isoDir $OutputIso
if ($LASTEXITCODE -ne 0) { throw "oscdimg -> $LASTEXITCODE" }

$size = [math]::Round((Get-Item $OutputIso).Length / 1GB, 2)
Write-Host "`nГотово: $OutputIso ($size ГБ)" -ForegroundColor Green
Write-Host 'Запишите на флешку через Rufus (схема GPT, UEFI). При вопросе Rufus о «настройке установки» снимите все галочки — всё уже вшито.'
