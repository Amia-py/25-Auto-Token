#Requires -RunAsAdministrator
<#
    一次性修复 25-Auto-Token 的计划任务链（电池供电、满电约 30-50 分钟的机器）。

    要修的四件事：
      1. 唤醒定时器被禁用（powercfg RTCWAKE=0），WakeToRun 形同虚设；
      2. 关机任务 DisallowStartIfOnBatteries=true，电池上根本不启动；
      3. Boot 任务要求用户已登录（InteractiveToken），从未运行过；
      4. 09:55 唤醒到 10:30 关机共 35 分钟，超过实际续航。

    改完后的链条（两个定时档）：
      白天档 09:55 RTC 唤醒 -> 冷启动 -> SYSTEM 签到(约 1 分钟) -> 没人用就关机
      25 点档 01:00 BIOS RTC 冷启动 -> 开机任务签到 -> 断电任务关机
      关机后零耗电，第二天同一个闹钟再叫醒；电池一天只掉几个百分点。
      有人登录时 6 分钟后再补跑一次，补上只有用户会话才能续期的后端（CodeArts）。
      本机账号是空密码，开机自动登录，所以每档都有用户身份的断电任务：
      键鼠空闲且开机在对应窗口内才关机，真有人在用就不动。

    如果 C 盘能腾出约 40% 内存的空间，会自动改用休眠（保留登录会话，唤醒更快）。

    用法（管理员 PowerShell）：
        powershell -ExecutionPolicy Bypass -File .\apply-schedule-fix.ps1
#>

$ErrorActionPreference = 'Continue'
$root = 'D:\KaiFa\wb-proxy\25-Auto-Token'
$sid  = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value

function Step($text) { Write-Host "`n== $text ==" -ForegroundColor Cyan }

# ---------------------------------------------------------------- 1. 休眠（可选）
Step '休眠能力（能开就开，开不了走关机）'
$freeGB = [math]::Round((Get-PSDrive C).Free / 1GB, 1)
$ramGB  = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
$needGB = [math]::Round($ramGB * 0.4, 1)

if ($freeGB -gt ($needGB + 2)) {
    powercfg /hibernate /type reduced 2>&1 | Out-Null
    powercfg /hibernate on 2>&1 | Out-Null
}
if (Test-Path 'C:\hiberfil.sys') {
    Write-Host "  休眠可用（hiberfil.sys 已存在）"
} else {
    Write-Host "  C 盘可用 ${freeGB} GB，精简休眠约需 ${needGB} GB -> 跳过休眠，改走关机" -ForegroundColor Yellow
}

Step '启用唤醒定时器（AC/DC）'
powercfg /setacvalueindex SCHEME_CURRENT SUB_SLEEP RTCWAKE 1 2>&1 | Out-Null
powercfg /setdcvalueindex SCHEME_CURRENT SUB_SLEEP RTCWAKE 1 2>&1 | Out-Null
powercfg /setactive SCHEME_CURRENT 2>&1 | Out-Null
$wake = powercfg /q SCHEME_CURRENT SUB_SLEEP RTCWAKE 2>&1
$ac = (($wake | Select-String '当前交流电源设置索引' | Select-Object -Last 1) -replace '.*索引:\s*', '').Trim()
$dc = (($wake | Select-String '当前直流电源设置索引' | Select-Object -Last 1) -replace '.*索引:\s*', '').Trim()
Write-Host "  RTCWAKE ac=$ac dc=$dc （期望 0x00000001）"

# ---------------------------------------------------------------- 2. 任务 XML
$commonSettings = @'
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
'@

$wakeXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>09:55 从关机/休眠唤醒并自动签到；签完若无人使用立刻断电（电池续航约 30-50 分钟）。</Description>
    <URI>\25-Auto-Token-WakeAndCheckin</URI>
  </RegistrationInfo>
  <Principals>
    <Principal id="Author">
      <UserId>$sid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
$commonSettings
    <ExecutionTimeLimit>PT20M</ExecutionTimeLimit>
    <StartWhenAvailable>true</StartWhenAvailable>
    <WakeToRun>true</WakeToRun>
    <IdleSettings>
      <Duration>PT10M</Duration>
      <WaitTimeout>PT1H</WaitTimeout>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
  </Settings>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>2026-12-13T09:55:00+08:00</StartBoundary>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$root\run-checkin.ps1" -AutoPowerOff</Arguments>
    </Exec>
  </Actions>
</Task>
"@

$bootXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>开机 2 分钟后自动签到（SYSTEM，未登录也跑）；无人登录且在电池上时签完自动关机。</Description>
    <URI>\25-Auto-Token-Boot</URI>
  </RegistrationInfo>
  <Principals>
    <Principal id="Author">
      <UserId>S-1-5-18</UserId>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
$commonSettings
    <ExecutionTimeLimit>PT20M</ExecutionTimeLimit>
    <StartWhenAvailable>false</StartWhenAvailable>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
  </Settings>
  <Triggers>
    <BootTrigger>
      <StartBoundary>2026-12-04T18:09:00</StartBoundary>
      <Delay>PT2M</Delay>
    </BootTrigger>
  </Triggers>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$root\run-checkin.ps1" -AutoPowerOff</Arguments>
    </Exec>
  </Actions>
</Task>
"@

$powerOffXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>10:00 起每 2 分钟兜底：当天签到完成、在电池上、无人登录就断电。</Description>
    <URI>\25-Auto-Token-PowerOffAfterCheckin</URI>
  </RegistrationInfo>
  <Principals>
    <Principal id="Author">
      <UserId>S-1-5-18</UserId>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
$commonSettings
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <StartWhenAvailable>false</StartWhenAvailable>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
  </Settings>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>2026-12-13T10:00:00+08:00</StartBoundary>
      <Repetition>
        <Interval>PT2M</Interval>
        <Duration>PT20M</Duration>
        <StopAtDurationEnd>false</StopAtDurationEnd>
      </Repetition>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$root\power-off-after-checkin.ps1"</Arguments>
    </Exec>
  </Actions>
</Task>
"@

$nightXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>25 点档：01:00 全后端签到；配合 BIOS RTC 冷启动或 WakeToRun 叫醒，签完自动断电。</Description>
    <URI>\25-Auto-Token-Checkin-0100</URI>
  </RegistrationInfo>
  <Principals>
    <Principal id="Author">
      <UserId>$sid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
$commonSettings
    <ExecutionTimeLimit>PT20M</ExecutionTimeLimit>
    <StartWhenAvailable>true</StartWhenAvailable>
    <WakeToRun>true</WakeToRun>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
  </Settings>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>2026-12-06T01:00:00+08:00</StartBoundary>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$root\run-checkin.ps1" -AutoPowerOff</Arguments>
      <WorkingDirectory>$root</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@

# 夜档兜底断电：SYSTEM + 用户两实例，01:05 起每 2 分钟到 01:45。
# 和白天档同样的双主体理由：空密码自动登录让 SYSTEM 永远看到“有人”，
# 用户实例用键鼠空闲判断，确保 BIOS 01:00 冷启动后无人时能真正断电。
$nightPowerOffSystemXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>25 点档兜底断电（SYSTEM）：01:05 起每 2 分钟，签到完成且无人登录时关机。</Description>
    <URI>\25-Auto-Token-PowerOffNight-System</URI>
  </RegistrationInfo>
  <Principals>
    <Principal id="Author">
      <UserId>S-1-5-18</UserId>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
$commonSettings
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <StartWhenAvailable>false</StartWhenAvailable>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
  </Settings>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>2026-12-13T01:05:00+08:00</StartBoundary>
      <Repetition>
        <Interval>PT2M</Interval>
        <Duration>PT40M</Duration>
        <StopAtDurationEnd>false</StopAtDurationEnd>
      </Repetition>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$root\power-off-after-checkin.ps1"</Arguments>
    </Exec>
  </Actions>
</Task>
"@

$nightPowerOffUserXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>25 点档兜底断电（用户）：01:05 起每 2 分钟，键鼠空闲且开机在夜窗内时关机。</Description>
    <URI>\25-Auto-Token-PowerOffNight-User</URI>
  </RegistrationInfo>
  <Principals>
    <Principal id="Author">
      <UserId>$sid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
$commonSettings
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <StartWhenAvailable>false</StartWhenAvailable>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
  </Settings>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>2026-12-13T01:05:00+08:00</StartBoundary>
      <Repetition>
        <Interval>PT2M</Interval>
        <Duration>PT40M</Duration>
        <StopAtDurationEnd>false</StopAtDurationEnd>
      </Repetition>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "$root\power-off-after-checkin.ps1"</Arguments>
      <WorkingDirectory>$root</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@

$logonXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>登录 6 分钟后补签：当天若仍有待补签后端（如 CodeArts 凭据只能在用户会话里续期），用当前用户身份补跑一次。</Description>
    <URI>\25-Auto-Token-AfterLogon</URI>
  </RegistrationInfo>
  <Principals>
    <Principal id="Author">
      <UserId>$sid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
$commonSettings
    <ExecutionTimeLimit>PT20M</ExecutionTimeLimit>
    <StartWhenAvailable>false</StartWhenAvailable>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
  </Settings>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$sid</UserId>
      <Delay>PT6M</Delay>
    </LogonTrigger>
  </Triggers>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "$root\run-checkin.ps1"</Arguments>
      <WorkingDirectory>$root</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@

$powerOffUserXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>10:00 起每 2 分钟、以用户身份兜底断电：本机空密码自动登录，SYSTEM 永远看到有人登录，改用键鼠空闲判断。</Description>
    <URI>\25-Auto-Token-PowerOffWhenIdle</URI>
  </RegistrationInfo>
  <Principals>
    <Principal id="Author">
      <UserId>$sid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
$commonSettings
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <StartWhenAvailable>false</StartWhenAvailable>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
  </Settings>
  <Triggers>
    <CalendarTrigger>
      <StartBoundary>2026-12-13T10:00:00+08:00</StartBoundary>
      <Repetition>
        <Interval>PT2M</Interval>
        <Duration>PT20M</Duration>
        <StopAtDurationEnd>false</StopAtDurationEnd>
      </Repetition>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "$root\power-off-after-checkin.ps1"</Arguments>
      <WorkingDirectory>$root</WorkingDirectory>
    </Exec>
  </Actions>
</Task>
"@

# ---------------------------------------------------------------- 3. 注册
Step '注册/更新计划任务'

$tasks = @(
    @{ Name = '25-Auto-Token-WakeAndCheckin';        Xml = $wakeXml },
    @{ Name = '25-Auto-Token-Boot';                  Xml = $bootXml },
    @{ Name = '25-Auto-Token-PowerOffAfterCheckin';  Xml = $powerOffXml },
    @{ Name = '25-Auto-Token-PowerOffWhenIdle';      Xml = $powerOffUserXml },
    @{ Name = '25-Auto-Token-Checkin-0100';          Xml = $nightXml },
    @{ Name = '25-Auto-Token-PowerOffNight-System';  Xml = $nightPowerOffSystemXml },
    @{ Name = '25-Auto-Token-PowerOffNight-User';    Xml = $nightPowerOffUserXml },
    @{ Name = '25-Auto-Token-AfterLogon';            Xml = $logonXml }
)

foreach ($t in $tasks) {
    try {
        Register-ScheduledTask -TaskName $t.Name -Xml $t.Xml -Force -ErrorAction Stop | Out-Null
        Write-Host "  ok  $($t.Name)"
    } catch {
        Write-Host "  FAIL  $($t.Name): $($_.Exception.Message)" -ForegroundColor Red
    }
}

foreach ($old in '25-Auto-Token-ShutdownAfterCheckin', '25-Auto-Token-HibernateAfterCheckin') {
    if (Get-ScheduledTask -TaskName $old -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $old -Confirm:$false
        Write-Host "  removed $old"
    }
}

# ---------------------------------------------------------------- 4. 核对
Step '核对'
Get-ScheduledTask -TaskName '25-Auto-Token-*' |
    ForEach-Object {
        $i = $_ | Get-ScheduledTaskInfo
        [pscustomobject]@{
            任务     = $_.TaskName
            状态     = $_.State
            电池可跑 = -not $_.Settings.DisallowStartIfOnBatteries
            唤醒     = $_.Settings.WakeToRun
            主体     = $_.Principal.UserId
            下次运行 = $i.NextRunTime
        }
    } | Format-Table -AutoSize

Write-Host '完成。' -ForegroundColor Green
