# 25-Auto-Token 计划任务共用函数（被 run-checkin.ps1 / power-off-after-checkin.ps1 点引用）。
# 路径相对脚本自身，换机器不用改。

$script:CheckinRoot = $PSScriptRoot
$script:CheckinLog  = Join-Path $script:CheckinRoot 'boot-checkin.log'

# 无人值守自动断电只在这两个时间窗内生效，避免补跑任务把正在用电脑的人关掉。
# 白天档：RTC 09:55 唤醒签到；25 点档：BIOS 01:00 冷启动签到（次日凌晨）。
$script:PowerOffWindowStart = [TimeSpan]'09:50'
$script:PowerOffWindowEnd   = [TimeSpan]'10:45'
$script:NightWindowStart    = [TimeSpan]'00:50'
$script:NightWindowEnd      = [TimeSpan]'01:45'
# 至少多少分钟没有任何键鼠输入才算“没人在用”；锁屏则直接视为无人。
$script:IdleMinutesRequired = 5

function Write-CheckinLog {
    param([string]$Message)
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    # 多个任务可能同时写同一个日志，抢占时重试几次。
    for ($i = 0; $i -lt 6; $i++) {
        try {
            Add-Content -LiteralPath $script:CheckinLog -Value $line -Encoding utf8 -ErrorAction Stop
            return
        } catch {
            Start-Sleep -Milliseconds 250
        }
    }
    Write-Output $line
}

function Get-BatteryInfo {
    $b = Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus -ErrorAction SilentlyContinue
    if (-not $b) {
        return [pscustomobject]@{ Present = $false; Percent = $null; OnAc = $true }
    }
    $full = (Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue).FullChargedCapacity
    $pct = $null
    if ($full -and $full -gt 0) {
        $pct = [int][math]::Round(100.0 * $b.RemainingCapacity / $full)
    }
    [pscustomobject]@{ Present = $true; Percent = $pct; OnAc = [bool]$b.PowerOnline }
}

function Get-IdleMinutes {
    if (-not ('Win32.IdleProbe' -as [type])) {
        Add-Type -Namespace Win32 -Name IdleProbe -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
[DllImport("user32.dll")]
public static extern bool GetLastInputInfo(ref LASTINPUTINFO info);
[DllImport("kernel32.dll")]
public static extern uint GetTickCount();
'@
    }
    $info = [Win32.IdleProbe+LASTINPUTINFO]::new()
    $info.cbSize = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf($info)
    if (-not [Win32.IdleProbe]::GetLastInputInfo([ref]$info)) { return 0 }
    $idle = [int64][Win32.IdleProbe]::GetTickCount() - [int64]$info.dwTime
    if ($idle -lt 0) { $idle += 4294967296 }
    return [math]::Round($idle / 60000.0, 1)
}

# 读取控制台会话的锁屏状态与键鼠空闲分钟数。
# SYSTEM 会话自己的 GetLastInputInfo 只能拿到 session 0，必须用 WTS 查物理控制台会话。
function Get-ConsoleSessionInfo {
    if (-not ('Win32.WtsProbe' -as [type])) {
        Add-Type -Namespace Win32 -Name WtsProbe -MemberDefinition @'
[DllImport("wtsapi32.dll", SetLastError = true)]
public static extern bool WTSQuerySessionInformationW(IntPtr server, uint sessionId, int infoClass, out IntPtr buffer, out uint bytes);
[DllImport("wtsapi32.dll")]
public static extern void WTSFreeMemory(IntPtr ptr);
[DllImport("kernel32.dll")]
public static extern uint WTSGetActiveConsoleSessionId();
'@
    }
    $sid = [Win32.WtsProbe]::WTSGetActiveConsoleSessionId()
    if ($sid -eq 0xFFFFFFFF) { return $null }
    $buf = [IntPtr]::Zero
    $len = [uint32]0
    if (-not [Win32.WtsProbe]::WTSQuerySessionInformationW([IntPtr]::Zero, $sid, 24, [ref]$buf, [ref]$len)) {
        return $null
    }
    try {
        # 实测该版本 WTSInfo(24) 的偏移：WinStation 32 / Domain 96 / UserName 130，
        # LastInputTime 200，CurrentTime 208。
        $winStation = [Runtime.InteropServices.Marshal]::PtrToStringUni([IntPtr]::Add($buf, 32), 32).Trim([char]0)
        $domain     = [Runtime.InteropServices.Marshal]::PtrToStringUni([IntPtr]::Add($buf, 96), 17).Trim([char]0)
        $userName   = [Runtime.InteropServices.Marshal]::PtrToStringUni([IntPtr]::Add($buf, 130), 21).Trim([char]0)
        $lastInput  = [Runtime.InteropServices.Marshal]::ReadInt64($buf, 200)
        $current    = [Runtime.InteropServices.Marshal]::ReadInt64($buf, 208)
    } finally {
        [Win32.WtsProbe]::WTSFreeMemory($buf)
    }
    $idle = $null
    if ($lastInput -gt 0) {
        try {
            $lastUtc = [DateTime]::FromFileTimeUtc([int64]$lastInput)
            $nowUtc  = if ($current -gt 0) { [DateTime]::FromFileTimeUtc([int64]$current) } else { [DateTime]::UtcNow }
            $idle = [math]::Round(($nowUtc - $lastUtc).TotalMinutes, 1)
            if ($idle -lt 0) { $idle = 0 }
        } catch {}
    }
    return [pscustomobject]@{
        SessionId   = $sid
        UserName    = $userName
        Domain      = $domain
        WinStation  = $winStation
        IdleMinutes = $idle
        Locked      = [bool](Get-Process -Name LogonUI -ErrorAction SilentlyContinue)
    }
}

function Test-PowerOffWindow {
    $t = (Get-Date).TimeOfDay
    $day  = ($t -ge $script:PowerOffWindowStart -and $t -le $script:PowerOffWindowEnd)
    $night = ($t -ge $script:NightWindowStart -and $t -le $script:NightWindowEnd)
    return ($day -or $night)
}

# 本次开机时刻是否落在断电窗口内（用“时:分”判断，兼容 01:00 冷启动）。
function Test-BootInPowerOffWindow {
    param([datetime]$Boot)
    if (-not $Boot) { return $false }
    $t = $Boot.TimeOfDay
    return (($t -ge $script:PowerOffWindowStart -and $t -le $script:PowerOffWindowEnd) -or
            ($t -ge $script:NightWindowStart -and $t -le $script:NightWindowEnd))
}

function Test-CanHibernate {
    return (Test-Path 'C:\hiberfil.sys')
}

function Test-InteractiveUserLoggedOn {
    return [bool](Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).UserName
}

function Test-IsSystemAccount {
    return ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18')
}

# ---------------------------------------------------------------- DNS 兜底
# 开机后路由器 DNS 常常几十秒不响应（12-13 早晨就是这样全灭的）。
# 系统 DNS 连续失败时，临时把活动网卡切到公网 DNS；跑完立刻还原成原来的配置。
$script:DnsFallbackServers = @('223.5.5.5', '119.29.29.29')
$script:DnsStateFile       = Join-Path $script:CheckinRoot '.dns-fallback.json'
$script:NetworkProbeHosts  = @('copilot.tencent.com', 'api.trae.cn')

function Get-ActiveIPv4InterfaceIndex {
    $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
             Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' } |
             Sort-Object RouteMetric | Select-Object -First 1
    if ($route) {
        $ad = Get-NetAdapter -InterfaceIndex $route.ifIndex -ErrorAction SilentlyContinue
        if ($ad -and $ad.Status -eq 'Up') { return [int]$route.ifIndex }
    }
    # WARP 之类的隧道会让默认路由表变空；退而求其次，找有网关、地址不是 link-local 的 Up 网卡。
    $ipc = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
           Where-Object { $_.NetAdapter.Status -eq 'Up' -and $_.IPv4DefaultGateway -and $_.IPv4Address.IPAddress -notlike '169.254.*' } |
           Sort-Object { $_.NetAdapter.InterfaceMetric } | Select-Object -First 1
    if ($ipc) { return [int]$ipc.InterfaceIndex }
    return $null
}

function Test-DnsReady {
    # -DnsOnly 避免 NetBIOS/LLMNR 误报；-QuickTimeout 失败时约 1 秒就返回。
    foreach ($h in $script:NetworkProbeHosts) {
        try {
            $r = Resolve-DnsName $h -Type A -DnsOnly -QuickTimeout -ErrorAction Stop
            if ($r) { return $true }
        } catch {}
    }
    return $false
}

# 判断某个网卡原本用的是 DHCP 还是静态 DNS。
# Get-DnsClientServerAddress 只给“当前生效地址”，分不出来源，所以对照注册表里的 DhcpNameServer：
# 两者一致就是 DHCP，还原时必须用 ResetServerAddresses，不能把 DHCP 地址写成静态的。
function Get-DnsConfigState {
    param([int]$IfIndex)
    $servers = @((Get-DnsClientServerAddress -InterfaceIndex $IfIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses | Where-Object { $_ })
    $dhcp = @()
    $ad = Get-NetAdapter -InterfaceIndex $IfIndex -ErrorAction SilentlyContinue
    if ($ad) {
        $guid = $ad.InterfaceGuid.ToString().Trim('{', '}')
        $key  = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\{$guid}"
        $raw  = (Get-ItemProperty -Path $key -Name DhcpNameServer -ErrorAction SilentlyContinue).DhcpNameServer
        if ($raw) { $dhcp = @($raw -split '[, ]+' | Where-Object { $_ }) }
    }
    $isDhcp = ($servers.Count -gt 0 -and $dhcp.Count -eq $servers.Count -and -not (Compare-Object $servers $dhcp))
    [pscustomobject]@{ Dhcp = [bool]$isDhcp; Servers = $servers }
}

function Enable-DnsFallback {
    $ifIndex = Get-ActiveIPv4InterfaceIndex
    if (-not $ifIndex) {
        Write-CheckinLog 'dns fallback: no active IPv4 interface yet'
        return $false
    }
    $orig = Get-DnsConfigState $ifIndex
    # 第一次切换前记下原配置（DHCP 也记下来，但标记来源），还原时按来源处理。
    if (-not (Test-Path $script:DnsStateFile)) {
        $state = @{
            InterfaceIndex = $ifIndex
            Dhcp           = [bool]$orig.Dhcp
            Servers        = @($orig.Servers)
            At             = (Get-Date -Format o)
        } | ConvertTo-Json -Compress
        Set-Content -LiteralPath $script:DnsStateFile -Value $state -Encoding Ascii -ErrorAction SilentlyContinue
    }
    try {
        Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses $script:DnsFallbackServers -ErrorAction Stop
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        Write-CheckinLog ("dns fallback: if={0} -> {1} (was {2}: {3})" -f $ifIndex, ($script:DnsFallbackServers -join ','), $(if ($orig.Dhcp) { 'dhcp' } else { 'static' }), $(if ($orig.Servers.Count) { $orig.Servers -join ',' } else { 'none' }))
        return $true
    } catch {
        Write-CheckinLog "dns fallback: switch failed: $($_.Exception.Message)"
        return $false
    }
}

function Restore-DnsIfNeeded {
    if (-not (Test-Path $script:DnsStateFile)) { return }
    try {
        $state   = Get-Content -LiteralPath $script:DnsStateFile -Raw | ConvertFrom-Json
        $ifIdx   = [int]$state.InterfaceIndex
        $servers = @($state.Servers | Where-Object { $_ })
        # 旧状态文件没有 Dhcp 字段：有地址就按静态还原。
        $isDhcp  = if ($null -ne $state.Dhcp) { [bool]$state.Dhcp } else { ($servers.Count -eq 0) }
        if (-not $isDhcp -and $servers.Count -gt 0) {
            Set-DnsClientServerAddress -InterfaceIndex $ifIdx -ServerAddresses $servers -ErrorAction Stop
        } else {
            Set-DnsClientServerAddress -InterfaceIndex $ifIdx -ResetServerAddresses -ErrorAction Stop
        }
        Clear-DnsClientCache -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:DnsStateFile -Force -ErrorAction SilentlyContinue
        Write-CheckinLog ("dns fallback: restored if={0} ({1}: {2})" -f $ifIdx, $(if ($isDhcp) { 'dhcp' } else { 'static' }), $(if ($isDhcp) { 'reset' } elseif ($servers.Count) { $servers -join ',' } else { 'none' }))
    } catch {
        Write-CheckinLog "dns fallback: restore failed: $($_.Exception.Message)"
    }
}

# 等网络真正可用：先给系统 DNS 20 秒，仍不通就切公网 DNS，之后一直守到 Deadline。
# 返回值：ok / fallback / timeout
function Wait-NetworkReady {
    param([datetime]$Deadline, [int]$SwitchAfterSec = 20)
    $switched = $false
    $nextTry  = (Get-Date).AddSeconds($SwitchAfterSec)
    while ((Get-Date) -lt $Deadline) {
        if (Test-DnsReady) { return $(if ($switched) { 'fallback' } else { 'ok' }) }
        if (-not $switched -and (Get-Date) -ge $nextTry) {
            $switched = Enable-DnsFallback
            $nextTry  = (Get-Date).AddSeconds(30)
        }
        Start-Sleep -Seconds 3
    }
    return 'timeout'
}

# 跨会话的文件锁：SYSTEM 与用户会话的 Local\ 互斥量互不相认，
# 而 WorkBuddy 的 refresh token 不能被两个进程同时刷新。
function Enter-CheckinLock {
    param([int]$StaleMinutes = 15)
    $lock = Join-Path $script:CheckinRoot '.checkin.lock'
    for ($i = 0; $i -lt 3; $i++) {
        try {
            $fs = [IO.File]::Open($lock, 'CreateNew', 'Write', 'None')
            $sw = New-Object IO.StreamWriter($fs)
            $sw.Write("$PID $(Get-Date -Format o)")
            $sw.Flush()
            return [pscustomobject]@{ Path = $lock; Stream = $fs; Writer = $sw }
        } catch {
            try {
                $age = (Get-Date) - (Get-Item -LiteralPath $lock).LastWriteTime
                if ($age.TotalMinutes -gt $StaleMinutes) {
                    Remove-Item -LiteralPath $lock -Force -ErrorAction Stop
                    continue
                }
            } catch {}
            return $null
        }
    }
    return $null
}

function Exit-CheckinLock {
    param($Handle)
    if (-not $Handle) { return }
    try { $Handle.Writer.Dispose() } catch {}
    try { $Handle.Stream.Dispose() } catch {}
    try { Remove-Item -LiteralPath $Handle.Path -Force } catch {}
}

# 电池供电时优先休眠（保留会话，第二天唤醒还能跑交互式任务）；
# 休眠文件建不出来就关机——关机零耗电，靠 RTC 唤醒 + SYSTEM 任务补跑。
function Invoke-HostPowerOff {
    param([string]$Reason = '')

    Write-CheckinLog "power off requested: $Reason"

    if (Test-CanHibernate) {
        & shutdown.exe /h
        if ($LASTEXITCODE -eq 0) { return 0 }
        Write-CheckinLog "hibernate failed exit=$LASTEXITCODE, fallback to shutdown"
    }

    # 20 秒足够让人反悔（shutdown /a），又不至于把「开机后 10 分钟」耗在倒计时上。
    & shutdown.exe /s /t 20 /c '25-Auto-Token check-in done'
    return $LASTEXITCODE
}
