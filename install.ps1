#Requires -Version 5.1
<#
    25-Auto-Token 一键安装（Windows）

    做四件事：
      1. 探测 Python 3 与 Node（PATH -> 常见位置），不写死盘符
      2. 检查与 Mizuki-Router 的相邻目录布局（凭据共用）
      3. 手动跑一次签到，确认能连通后端
      4. 注册计划任务与唤醒定时器（调用 apply-schedule-fix.ps1，需管理员）

    用法：
      powershell -ExecutionPolicy Bypass -File .\install.ps1
      powershell -ExecutionPolicy Bypass -File .\install.ps1 -SkipSchedule   # 只装不注册任务

    注意：本项目不携带任何后端凭据，读取 ../Mizuki-Router/backends/。
    部署顺序：先装 Mizuki-Router 并放好凭据，再装本项目。
#>
param(
    [switch]$SkipSchedule,
    [switch]$SkipTest
)
$ErrorActionPreference = 'Stop'
$Here = $PSScriptRoot
$Parent = Split-Path -Parent $Here
$Router = Join-Path $Parent 'Mizuki-Router'

function Step($n,$t){ Write-Host "`n[$n] $t" -ForegroundColor Cyan }
function Info($t){ Write-Host "    $t" -ForegroundColor Gray }
function Warn($t){ Write-Host "    $t" -ForegroundColor Yellow }
function Ok($t){ Write-Host "    $t" -ForegroundColor Green }
function Fail($t){ Write-Host "    $t" -ForegroundColor Red }

# ---------- 1. 运行时 ----------
Step 1 '探测 Python / Node'
$py = $null
foreach($c in @('python','python3','py')){
    $cmd = Get-Command $c -ErrorAction SilentlyContinue
    if ($cmd) { $v = & $cmd.Source --version 2>&1; if ("$v" -match 'Python 3') { $py = $cmd.Source; break } }
}
if (-not $py) {
    foreach($p in @("$env:LOCALAPPDATA\Programs\Python\Python311\python.exe",'D:\Python311\python.exe')) {
        if ($p -and (Test-Path $p)) { $py = $p; break }
    }
}
if (-not $py) { Fail '没有 Python 3。请从 https://www.python.org/ 安装并勾选 Add to PATH。'; exit 1 }
Ok "Python: $py ($(& $py --version 2>&1))"

$node = $null
$cmd = Get-Command node -ErrorAction SilentlyContinue
if ($cmd) { $node = $cmd.Source } elseif (Test-Path 'D:\nodejs\node.exe') { $node = 'D:\nodejs\node.exe' }
if ($node) { Ok "Node: $node ($(& $node --version 2>&1))" }
else { Warn '未找到 Node；只用 Python 的签到后端仍可跑，Trae/Qoder/AutoClaw 子脚本会跳过。' }

# ---------- 2. 与 Router 的布局 ----------
Step 2 '检查与 Mizuki-Router 的布局'
if (-not (Test-Path (Join-Path $Router 'backends'))) {
    Fail "找不到 $Router\backends。请先安装 Mizuki-Router 并放好凭据，两者需同级目录。"
    exit 1
}
$creds = @(Get-ChildItem (Join-Path $Router 'backends') -Filter '*.json' -ErrorAction SilentlyContinue)
Ok "共享凭据目录就绪：$($creds.Count) 个凭据文件"
if ($creds.Count -eq 0) { Warn '凭据目录是空的；签到会全部跳过。请先按 Mizuki-Router 的 README 接好后端。' }

# ---------- 3. 试跑 ----------
if (-not $SkipTest) {
    Step 3 '手动跑一次签到'
    $old = $env:PYTHONIOENCODING
    $env:PYTHONIOENCODING = 'utf-8'
    try {
        & $py (Join-Path $Here 'auto-checkin.py') 2>&1 | Select-Object -Last 15
        Ok '试跑结束。详细结果见 checkin-log.jsonl。'
    } catch { Warn "试跑出错：$($_.Exception.Message)（不影响后续安装）" }
    finally { $env:PYTHONIOENCODING = $old }
}

# ---------- 4. 计划任务 ----------
if (-not $SkipSchedule) {
    Step 4 '注册计划任务与唤醒定时器'
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $admin) {
        Warn '当前不是管理员。请右键「以管理员身份运行」重新执行，或手动运行 apply-schedule-fix.ps1。'
    } else {
        & (Join-Path $Here 'apply-schedule-fix.ps1') 2>&1 | Select-Object -Last 20
        Ok '计划任务已注册。'
    }
}

Write-Host ''
Ok '完成。'
Info '25 点档：BIOS 设 01:00 定时开机；详见 README 的 BIOS 教程。'
Info '查看日志：Get-Content checkin-log.jsonl -Tail 20'
