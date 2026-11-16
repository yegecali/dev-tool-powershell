@echo off
rem Lanzador de dev-tool para cmd.exe (y para PowerShell con politica de ejecucion restringida).
rem Usa PowerShell 7 (pwsh) si esta instalado; si no, Windows PowerShell 5.1.
setlocal
where pwsh >nul 2>nul
if %errorlevel%==0 (set "DEVTOOL_PS=pwsh") else (set "DEVTOOL_PS=powershell")
%DEVTOOL_PS% -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0dev-tool.ps1" %*
exit /b %errorlevel%
