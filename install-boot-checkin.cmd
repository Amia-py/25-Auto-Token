@echo off
chcp 65001 >nul
title 25-Auto-Token 开机自动签到 - 安装任务
color 0A

echo ============================================
echo   25-Auto-Token 开机自动签到 - 管理员任务安装
echo ============================================
echo.

REM ---- 检查管理员权限；不是就自提权（弹 UAC）----
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [*] 当前不是管理员，正在请求提权...
    echo [*] 请在弹出的 UAC 窗口点"是"
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo [*] 已获取管理员权限
echo.

REM ---- 用 PowerShell 注册 AtStartup 任务（SYSTEM + 2分钟延迟）----
echo [*] 正在注册开机任务 25-Auto-Token-Boot ...
powershell -NoProfile -ExecutionPolicy Bypass -File "D:\KaiFa\wb-proxy\25-Auto-Token\install-boot-task-admin.ps1"

echo.
echo ============================================
echo   完成。按任意键退出...
echo ============================================
pause >nul
