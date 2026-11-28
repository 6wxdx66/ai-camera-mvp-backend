@echo off
chcp 65001 >nul
cd /d "%~dp0"

echo.
echo 先确保后端已经在 8000 端口运行（VS Code 按 F5）。
echo 这个窗口会出现一个 https://....lhr.life 地址。
echo 把地址发给队友，或者填进安卓 App 的“服务器地址”设置。
echo 关掉这个窗口，公网地址就失效。
echo.

ssh -T -o StrictHostKeyChecking=no -o ServerAliveInterval=30 -o ExitOnForwardFailure=yes -R 80:127.0.0.1:8000 nokey@localhost.run

echo.
echo 隧道已断开。重新双击本文件可再开一个。
pause
