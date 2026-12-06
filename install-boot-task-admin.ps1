# Install the boot-time (unattended, before login) auto check-in task.
# MUST be run elevated (Administrator). UAC prompt expected if launched via RunAs.
$ErrorActionPreference = 'Stop'
$root = 'D:\KaiFa\wb-proxy\Mizuki-Router'
$checkin = 'D:\KaiFa\wb-proxy\25-Auto-Token'
$taskName = '25-Auto-Token-Boot'
$script = "$checkin\run-checkin.ps1"

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$p = New-Object Security.Principal.WindowsPrincipal($id)
if (-not $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Error "NOT ADMIN - please run elevated"
  exit 1
}

$action = New-ScheduledTaskAction -Execute 'powershell.exe' `
  -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script`"" `
  -WorkingDirectory $checkin

# AtStartup: runs at boot, before any user logs in (SYSTEM context via S4U).
$trigger = New-ScheduledTaskTrigger -AtStartup
$trigger.Delay = 'PT2M'   # wait 2 min for network

$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest

$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
  -DontStopIfGoingOnBatteries -StartWhenAvailable `
  -ExecutionTimeLimit (New-TimeSpan -Minutes 15)

Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
Register-ScheduledTask -TaskName $taskName -Trigger $trigger -Action $action `
  -Principal $principal -Settings $settings `
  -Description '开机(未登录)自动运行 Mizuki-Router 全后端签到' -Force | Out-Null

$t = Get-ScheduledTask -TaskName $taskName
Write-Output "OK registered: $taskName state=$($t.State)"
$t.Triggers | ForEach-Object { Write-Output "  trigger: $($_.CimClass.CimClassName) delay=$($_.Delay)" }
$t.Principal | ForEach-Object { Write-Output "  principal: $($_.UserId) runlevel=$($_.RunLevel)" }
