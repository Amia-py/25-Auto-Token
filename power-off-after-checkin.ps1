# 兜底断电：早晨签到跑完后把机器关掉（或休眠，如果休眠文件建得出来）。
#
# 有两个实例，同一个脚本：
#   - SYSTEM 任务（10:00 起每 2 分钟）：通过 WTS 查控制台会话，锁屏或空闲 ≥5 分钟就关；
#   - 用户任务（同样时段，InteractiveToken）：判定同上，锁屏直接放行。
# 这样就不再依赖“有没有人登录”——本机空密码自动登录，SYSTEM 永远能看到用户会话。
#
# -Force 会跳过时间窗、日锁和键鼠空闲检查，电池上会直接关机；只想看判定结果用 -DryRun。
param([switch]$Force, [switch]$DryRun)

$checkin = $PSScriptRoot
$log     = Join-Path $checkin 'boot-checkin.log'

. (Join-Path $checkin 'checkin-common.ps1')

$now   = Get-Date
$today = $now.ToString('yyyy-MM-dd')

if (-not $Force -and -not (Test-PowerOffWindow)) {
    Write-CheckinLog "power off task: outside power-off windows 09:50-10:45 / 00:50-01:45 ($($now.ToString('HH:mm'))), skip"
    exit 0
}

$done = Select-String -LiteralPath $log -Pattern "^$today .*boot check-in done" -ErrorAction SilentlyContinue
if (-not $done -and -not $Force) {
    Write-CheckinLog 'power off task: no check-in done marker today, skip'
    exit 0
}

# 别在签到/补签还在跑的时候关机：锁被占着就放弃这一轮，2 分钟后再看。
$probe = Enter-CheckinLock
if (-not $probe) {
    Write-CheckinLog 'power off task: a check-in is still running, skip'
    exit 0
}
Exit-CheckinLock $probe

# 签到中途崩掉时可能留下临时静态 DNS，顺手还原，别让它过夜。
Restore-DnsIfNeeded

$batt = Get-BatteryInfo

if (-not $batt.Present) {
    Write-CheckinLog 'power off task: no battery, skip'
    exit 0
}
if ($batt.OnAc) {
    Write-CheckinLog "power off task: on AC ($($batt.Percent)%), skip"
    exit 0
}

$boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
$bootTod = if ($boot) { $boot.TimeOfDay } else { [TimeSpan]::Zero }
$bootInWindow = (($bootTod -ge $script:PowerOffWindowStart -and $bootTod -le $script:PowerOffWindowEnd) -or
                 ($bootTod -ge $script:NightWindowStart -and $bootTod -le $script:NightWindowEnd))
if (-not $Force -and $boot -and -not $bootInWindow) {
    Write-CheckinLog "power off task: booted outside window ($($boot.ToString('HH:mm'))), skip"
    exit 0
}

$sess = Get-ConsoleSessionInfo
$idle = if ($sess) { $sess.IdleMinutes } else { $null }
$locked = if ($sess) { $sess.Locked } else { $false }
$sinceBoot = if ($boot) { ($now - $boot).TotalMinutes } else { 0 }

if (Test-IsSystemAccount) {
    # SYSTEM 看不到用户会话的键鼠状态，但可以通过 WTS 查询控制台会话的空闲时间。
    if (-not $Force) {
        if (-not $sess) {
            Write-CheckinLog 'power off task: SYSTEM run, cannot query console session, skip'
            exit 0
        }
        if (-not $locked -and ($null -eq $idle -or $idle -lt $script:IdleMinutesRequired)) {
            Write-CheckinLog ("power off task: SYSTEM run, console active (user={0}, idle={1}m, locked={2}), skip" -f $sess.UserName, $idle, $locked)
            exit 0
        }
    }
} else {
    # 用户实例：锁屏直接放行；未锁屏则要求空闲满 5 分钟。
    if (-not $Force -and -not $locked -and ($null -eq $idle -or $idle -lt $script:IdleMinutesRequired)) {
        Write-CheckinLog ("power off task: user active (idle {0}m, up {1}m, locked={2}), skip" -f $idle, [math]::Round($sinceBoot, 1), $locked)
        exit 0
    }
}

if ($DryRun) {
    Write-CheckinLog ("power off task: dry run, would power off (battery $($batt.Percent)%)")
    exit 0
}

Invoke-HostPowerOff "fallback task, battery $($batt.Percent)%"
