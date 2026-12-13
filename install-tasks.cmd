@echo off
rem Register the four 25-Auto-Token scheduled tasks and enable wake timers.
rem Needs elevation; this script re-launches itself through UAC.
setlocal
set "PS1=%~dp0apply-schedule-fix.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','%PS1%'"
endlocal
