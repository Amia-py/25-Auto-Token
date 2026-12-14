# 25-Auto-Token 签到入口（计划任务 / 开机 / 手动通用）。
#
# 相比旧版增加：
#   - 跨会话文件锁：SYSTEM 任务和用户任务同时追跑时只让一个真正执行；
#   - DNS 就绪等待：开机后网络没起来不会白白全灭；
#   - 当天日锁：当天已经干净跑完就不再重复；
#   - -AutoPowerOff：无人值守唤醒跑完后立刻断电，把耗电窗口压到最短。
param(
    [switch]$AutoPowerOff,
    [switch]$Force
)

$ErrorActionPreference = 'SilentlyContinue'
$checkin = $PSScriptRoot
$log     = Join-Path $checkin 'boot-checkin.log'
$root    = Join-Path (Split-Path -Parent $checkin) 'Mizuki-Router'
$py      = if (Get-Command python -ErrorAction SilentlyContinue) { (Get-Command python).Source } else { 'python' }
$script  = Join-Path $checkin 'auto-checkin.py'

. (Join-Path $checkin 'checkin-common.ps1')

$lockHandle = Enter-CheckinLock

if (-not $lockHandle) {
    Write-CheckinLog 'skip: another check-in instance is running'
    exit 0
}

try {
    # 上一次运行如果中途崩溃，临时 DNS 可能还留着；先进来还原，再做别的判断。
    Restore-DnsIfNeeded

    $today = Get-Date -Format 'yyyy-MM-dd'
    $batt  = Get-BatteryInfo
    $battText = if ($batt.Present) {
        '{0}%{1}' -f $batt.Percent, $(if ($batt.OnAc) { ' AC' } else { ' battery' })
    } else { 'no battery' }

    # 当天日锁：只认“没有瞬时网络失败、也没有待补签后端”的那次运行。
    # pending 表示凭据过期且当前会话续不了（如 SYSTEM 下的 CodeArts），
    # 留给下一次登录时的补签任务处理，不能算今天的签到已经跑干净。
    $doneToday = Select-String -LiteralPath $log -Pattern "^$today .*boot check-in done .*transient=0 pending=0" -ErrorAction SilentlyContinue
    if ($doneToday -and -not $Force) {
        Write-CheckinLog "skip: clean run already done today ($battText)"
        exit 0
    }

    Write-CheckinLog "=== boot check-in start (autoPowerOff=$([bool]$AutoPowerOff) battery=$battText) ==="

    # 电量太低就别硬跑，签到中途硬断电反而什么都留不下。
    # 只有无人值守档（-AutoPowerOff）才替用户关机；登录补签时最多跳过。
    if ($batt.Present -and -not $batt.OnAc -and $batt.Percent -lt 10) {
        Write-CheckinLog "battery critical ($($batt.Percent)%), skip check-in"
        if ($AutoPowerOff) { Invoke-HostPowerOff "battery critical before check-in" }
        exit 0
    }

    # ---------------- 时间预算 ----------------
    # 无人值守档的硬要求：开机后 10 分钟内跑完并开始关机。
    # 给关机留 75 秒（含 20 秒倒计时），其余是签到预算。
    $boot = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).LastBootUpTime
    # 硬上限：开机后 8 分 45 秒（再留 75 秒给关机倒计时）。
    # 只有本次开机落在断电窗口内才套用，避免把晚上的登录补签也砍掉。
    $hardEnd = $null
    if ($boot -and (Test-BootInPowerOffWindow $boot)) {
        $hardEnd = $boot.AddMinutes(10).AddSeconds(-75)
    }
    if ($AutoPowerOff -and $boot) {
        # 硬要求：开机后 10 分钟内关机。任务被延迟就少跑，绝不把 deadline 往后顶。
        $deadline = $hardEnd
        if (-not $deadline) { $deadline = (Get-Date).AddMinutes(4) }
    } else {
        $deadline = (Get-Date).AddMinutes(8)
        if ($hardEnd -and $hardEnd -lt $deadline) { $deadline = $hardEnd }
    }
    $bootText = if ($boot) { $boot.ToString('HH:mm:ss') } else { '?' }
    Write-CheckinLog ("time budget: boot={0} deadline={1}" -f $bootText, $deadline.ToString('HH:mm:ss'))

    # ---------------- 等网络 ----------------
    # 系统 DNS 先给 20 秒；不通就临时切公网 DNS（跑完 Restore-DnsIfNeeded 还原）。
    # DNS 等待最多 150 秒，至少给后面的签到留 150 秒。
    $dnsWait = [math]::Min(150, [math]::Max(20, ($deadline - (Get-Date)).TotalSeconds - 150))
    $net = Wait-NetworkReady -Deadline ((Get-Date).AddSeconds($dnsWait))
    if ($net -eq 'timeout') {
        Write-CheckinLog 'warn: DNS still not ready, trying anyway'
    } else {
        Write-CheckinLog "network ready ($net)"
    }

    # 顺手确保反代在线（签到本身不经过 router）。
    $up = $false
    try { $up = (Invoke-WebRequest 'http://127.0.0.1:8899/health' -TimeoutSec 3 -UseBasicParsing).StatusCode -eq 200 } catch {}
    if (-not $up) {
        Write-CheckinLog 'router down, starting...'
        Start-Process 'D:\KaiFa\wb-proxy\Mizuki-Router\dist-lite\router-lite.exe' -WorkingDirectory 'D:\KaiFa\wb-proxy\Mizuki-Router\dist-lite' -WindowStyle Hidden
        Start-Sleep -Seconds 5
    }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $fail = 0
    $transient = 0
    $pending = 0

    # 瞬时失败（DNS / 连接被拒 / 超时）当场重试；401 这类持久失败不重试。
    # 最多 3 轮；距 deadline 不足 3 分钟时只跑一轮补签，不再启动完整重试。
    $left0 = ($deadline - (Get-Date)).TotalSeconds
    $maxAttempts = 0
    if ($left0 -lt 60) {
        Write-CheckinLog "time budget exhausted (${left0}s left), skip check-in"
        $fail = 1
        $transient = 1
    } elseif ($left0 -lt 180) {
        $maxAttempts = 1
        Write-CheckinLog "time budget: ${left0}s left, single pass only"
    } else {
        $maxAttempts = 3
    }
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
        $left = ($deadline - (Get-Date)).TotalSeconds
        if ($left -lt 60) {
            Write-CheckinLog "time budget exhausted (${left}s left), skip attempt $attempt"
            if ($attempt -eq 1 -and $fail -eq 0) { $fail = 1; $transient = 1 }
            break
        }
        if ($attempt -gt 1) {
            $pause = [int][math]::Max(5, [math]::Min(45, $left - 60))
            Write-CheckinLog "transient failures=$transient, retry in ${pause}s"
            Start-Sleep -Seconds $pause
        }

        # 让 Python 也知道截止时间：单个后端卡住时主动放弃，留给登录补签任务。
        $env:CHECKIN_BUDGET_END = [string]([DateTimeOffset]::new($deadline.AddSeconds(-10))).ToUnixTimeSeconds()

        $out = @(& $py $script 2>&1)
        foreach ($line in $out) { Write-CheckinLog ([string]$line) }

        $fail = @($out | Where-Object { [string]$_ -match '\] fail ' }).Count
        $transient = @($out | Where-Object {
            [string]$_ -match '\] fail ' -and [string]$_ -match 'HTTP 0|delivery HTTP 0|getaddrinfo|ECONN|ETIMEDOUT|timed out|Remote end closed|Connection reset'
        }).Count
        $pending = @($out | Where-Object { [string]$_ -match '\] pending ' }).Count

        # 一行输出都没有通常意味着 Python 直接崩了，不能当成“零失败”。
        if ($out.Count -eq 0) {
            Write-CheckinLog "ERROR python produced no output (exit=$LASTEXITCODE)"
            $fail = 1
            $transient = 1
        }

        if ($transient -eq 0) { break }
    }

    $sw.Stop()
    $endBatt = (Get-BatteryInfo).Percent
    Write-CheckinLog ('=== boot check-in done fail={0} transient={1} pending={2} dur={3}s batteryEnd={4} ===' -f $fail, $transient, $pending, [int]$sw.Elapsed.TotalSeconds, $endBatt)

    # 兜底 DNS 用完就还回去，别在机器上留下静态 DNS。
    Restore-DnsIfNeeded

    if (-not $AutoPowerOff) { exit 0 }

    # ---------------- 跑完就断电 ----------------
    $b2 = Get-BatteryInfo

    if (-not (Test-PowerOffWindow)) {
        Write-CheckinLog "auto power off skipped: outside power-off windows 09:50-10:45 / 00:50-01:45 ($((Get-Date).ToString('HH:mm')))"
        exit 0
    }
    if (-not $b2.Present) {
        Write-CheckinLog 'auto power off skipped: no battery'
        exit 0
    }
    if ($b2.OnAc) {
        Write-CheckinLog 'auto power off skipped: on AC'
        exit 0
    }

    $sess = Get-ConsoleSessionInfo
    $idle = if ($sess) { $sess.IdleMinutes } else { $null }
    $locked = if ($sess) { $sess.Locked } else { $false }

    if (Test-IsSystemAccount) {
        # SYSTEM 看不到用户会话的键鼠状态，但可以通过 WTS 查询控制台会话的空闲时间。
        if (-not $sess) {
            Write-CheckinLog 'auto power off skipped: cannot query console session'
            exit 0
        }
        if (-not $locked -and ($null -eq $idle -or $idle -lt $script:IdleMinutesRequired)) {
            Write-CheckinLog ("auto power off skipped: console active (user={0}, idle={1}m, locked={2})" -f $sess.UserName, $idle, $locked)
            exit 0
        }
        Invoke-HostPowerOff "SYSTEM run, console idle ${idle}m locked=$locked, battery $($b2.Percent)%, fail=$fail transient=$transient"
        exit 0
    }

    if (-not $locked -and ($null -eq $idle -or $idle -lt $script:IdleMinutesRequired)) {
        Write-CheckinLog "auto power off skipped: user active (idle ${idle}m, locked=$locked)"
        exit 0
    }
    Invoke-HostPowerOff "idle ${idle}m locked=$locked, battery $($b2.Percent)%, fail=$fail transient=$transient"
}
finally {
    Exit-CheckinLock $lockHandle
}
