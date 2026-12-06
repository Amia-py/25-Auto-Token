# Shut down the host after the boot check-in has run (BIOS RTC Wake flow).
# BIOS wakes the PC at 09:55 -> boot task check-ins -> this task shuts it down at 10:30.
$log = 'D:\KaiFa\wb-proxy\25-Auto-Token\boot-checkin.log'
function Log($m){ "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m" | Out-File $log -Append -Encoding utf8 }
Log "=== auto shutdown timer fired ==="
$today = Get-Date -Format 'yyyy-MM-dd'
$done = Select-String -Path $log -Pattern "$today.*boot check-in done" -ErrorAction SilentlyContinue
if ($done) {
  Log "check-in done today, shutting down"
  shutdown /s /t 30 /c "Mizuki-Router auto check-in done, shutting down"
} else {
  Log "no check-in done marker today, skip shutdown (safety)"
}
