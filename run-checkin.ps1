# 25-Auto-Token check-in wrapper (run at logon / boot).
# Ensures the router is up, then runs the all-backend check-in script.
$ErrorActionPreference = 'SilentlyContinue'
$root = 'D:\KaiFa\wb-proxy\Mizuki-Router'        # 反代（router 启动 + backends 凭据）
$checkin = 'D:\KaiFa\wb-proxy\25-Auto-Token'  # 签到项目
$log  = "$checkin\boot-checkin.log"
$py   = 'D:\Python311\python.exe'
$script = "$checkin\auto-checkin.py"

function Log($m){ "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Out-File $log -Append -Encoding utf8 }

Log "=== boot check-in start ==="

# Start router if not listening on 8899
$up = $false
try { $up = (Invoke-WebRequest 'http://127.0.0.1:8899/health' -TimeoutSec 3 -UseBasicParsing).StatusCode -eq 200 } catch {}
if (-not $up) {
  Log "router down, starting..."
  Start-Process 'D:\nodejs\node.exe' -ArgumentList "$root\router.cjs" -WorkingDirectory $root -WindowStyle Hidden
  Start-Sleep 5
}

# Run all-backend check-in
try {
  $out = & $py $script 2>&1
  foreach ($line in $out) { Log $line }
  Log "=== boot check-in done ==="
} catch {
  Log "ERROR $($_.Exception.Message)"
}
