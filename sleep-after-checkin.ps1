# Put the host back to sleep after the boot check-in has run.
# Runs as a scheduled task at 10:30 daily (after the 09:55 WOL wake + check-in).
$log = 'D:\KaiFa\wb-proxy\25-Auto-Token\boot-checkin.log'
function Log($m){ "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Out-File $log -Append -Encoding utf8 }
Log "=== auto sleep timer fired ==="
# Only sleep if the latest check-in log shows today's run completed
$today = Get-Date -Format 'yyyy-MM-dd'
$done = Select-String -Path $log -Pattern "$today.*boot check-in done" -ErrorAction SilentlyContinue
if ($done) {
  Log "check-in done today, going to sleep"
  # S3 sleep (most power saving while keeping WOL armed)
  Add-Type -AssemblyName System.Windows.Forms
  [System.Windows.Forms.Application]::SetSuspendState('Suspend', $false, $false)
} else {
  Log "no check-in done marker today, skip sleep (safety)"
}
