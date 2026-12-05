#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Откат основных изменений GameOS: службы, схема питания, политики обновлений,
    приоритеты Rust/CS2. Удалённые приложения возвращаются через Microsoft Store.
    Полный откат — через точку восстановления «GameOS before optimize» (rstrui.exe).
#>
$Backup = 'C:\GameOS\backup'

$svc = Join-Path $Backup 'services.csv'
if (Test-Path $svc) {
    $map = @{ 'Auto' = 'Automatic'; 'Manual' = 'Manual'; 'Disabled' = 'Disabled' }
    Import-Csv $svc | ForEach-Object {
        if ($map.ContainsKey($_.StartMode) -and (Get-Service $_.Name -ErrorAction SilentlyContinue)) {
            Set-Service $_.Name -StartupType $map[$_.StartMode] -ErrorAction SilentlyContinue
        }
    }
    Write-Host 'Службы восстановлены.'
} else { Write-Warning "Нет $svc — службы не восстановлены." }

$scheme = Join-Path $Backup 'powerscheme.txt'
if (Test-Path $scheme) { powercfg -setactive (Get-Content $scheme).Trim() }
powercfg -h on

Remove-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\Maintenance' -Recurse -Force -ErrorAction SilentlyContinue
$ifeo = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
foreach ($exe in 'RustClient.exe', 'cs2.exe') {
    Remove-Item "$ifeo\$exe\PerfOptions" -Recurse -Force -ErrorAction SilentlyContinue
}
Remove-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Real-Time Protection' 'DisableRealtimeMonitoring' -ErrorAction SilentlyContinue
Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction SilentlyContinue
DISM /Online /Set-ReservedStorageState /State:Enabled /Quiet 2>$null | Out-Null

Write-Host 'Готово. Перезагрузите ПК. Для полного отката: rstrui.exe → точка «GameOS before optimize».'
