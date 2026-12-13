# 兜底断电：早晨签到跑完后把机器关掉（或休眠，如果休眠文件建得出来）。
#
# 有两个实例，同一个脚本：
#   - SYSTEM 任务（10:00 起每 2 分钟）：没人登录就关；
#   - 用户任务（同样时段，InteractiveToken）：这台机器账号是空密码，
#     开机自动登录，SYSTEM 永远看到“有人登录着”。用户实例改用键鼠空闲时间判断：
#     开机后一直没人碰过（空闲≈开机时长）满 4 分钟就关，平时则要求空闲满 10 分钟。
#
# -Force 会跳过时间窗、日锁和键鼠空闲检查，电池上会直接关机；只想看判定结果用 -DryRun。
param([switch]$Force, [switch]$DryRun)

$checkin = 'D:\KaiFa\wb-proxy\25-Auto-Token'
$log     = Join-Path $checkin 'boot-checkin.log'

. (Join-Path $checkin 'checkin-common.ps1')

$now   = Get-Date
$today = $now.ToString('yyyy-MM-dd')

if (-not $Force -and -not (Test-PowerOffWindow)) {
    Write-CheckinLog "power off task: outside 09:50-10:45 window ($($now.ToString('HH:mm'))), skip"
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

if (Test-IsSystemAccount) {
    # SYSTEM 会话看不到用户的键鼠状态，只能保守地看有没有人登录。
    if (Test-InteractiveUserLoggedOn) {
        Write-CheckinLog 'power off task: SYSTEM run, interactive user logged on, skip'
        exit 0
    }
} else {
    # 用户实例：只处理“本次早晨唤醒后自动登录、但人不在”的情况。
    # 白天正常开机（09:50 之前）不应被这个任务关掉。
    $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
    if (-not $Force -and $boot -and $boot -lt $now.Date.Add($script:PowerOffWindowStart)) {
        Write-CheckinLog "power off task: booted before window ($($boot.ToString('HH:mm'))), skip"
        exit 0
    }
    $idle = Get-IdleMinutes
    # 自动登录本身不产生键鼠输入：开机后一直没人碰过时，空闲时间≈开机时长。
    # 这种情况安静满 4 分钟就可以关；否则仍要求 10 分钟空闲，真有人在用就不动。
    $sinceBoot = if ($boot) { ($now - $boot).TotalMinutes } else { 0 }
    $untouched = ($boot -and $idle -ge 4 -and $idle -ge ($sinceBoot - 1))
    if (-not $Force -and -not $untouched -and $idle -lt $script:IdleMinutesRequired) {
        Write-CheckinLog ("power off task: user active (idle {0}m, up {1}m), skip" -f $idle, [math]::Round($sinceBoot, 1))
        exit 0
    }
}

if ($DryRun) {
    Write-CheckinLog ("power off task: dry run, would power off (battery $($batt.Percent)%)")
    exit 0
}

Invoke-HostPowerOff "fallback task, battery $($batt.Percent)%"
