' Silent launcher for Mizuki-Router auto check-in (no console window).
' Put a shortcut to this file in the Startup folder to run at every login.
Set ws = CreateObject("WScript.Shell")
cmd = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ""D:\KaiFa\wb-proxy\25-Auto-Token\run-checkin.ps1"""
ws.Run cmd, 0, False
