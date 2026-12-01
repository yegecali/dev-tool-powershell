@echo off
rem Lanzador de la version PowerShell de dev-tool (la que esta en lib\*.ps1), preservado tal cual
rem mientras dura la migracion a Python (ver MIGRATION_PYTHON.md). Usalo para los comandos que
rem todavia no existen en dev-tool.cmd (Java/Maven, servicios, Jira/Confluence, Git, Doctor...).
rem Usa PowerShell 7 (pwsh) si esta instalado; si no, Windows PowerShell 5.1.
setlocal
rem Registro minimo del intento de lanzamiento (solo comandos internos de cmd.exe, sin crear otro
rem proceso): si un antivirus/EDR corporativo bloquea el lanzamiento de powershell/pwsh, esta linea
rem igual queda escrita y sirve para cruzar la hora con la consola de seguridad o el Visor de eventos.
set "DEVTOOL_LAUNCH_LOG=%LOCALAPPDATA%\dev-tool\logs\launch.log"
mkdir "%LOCALAPPDATA%\dev-tool\logs" >nul 2>nul
>>"%DEVTOOL_LAUNCH_LOG%" echo %date% %time% intento (ps): dev-tool-ps %* 2>nul
where pwsh >nul 2>nul
if %errorlevel%==0 (set "DEVTOOL_PS=pwsh") else (set "DEVTOOL_PS=powershell")
%DEVTOOL_PS% -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0dev-tool.ps1" %*
set "DEVTOOL_EXIT=%errorlevel%"
>>"%DEVTOOL_LAUNCH_LOG%" echo %date% %time% salida (ps): exit %DEVTOOL_EXIT% 2>nul
exit /b %DEVTOOL_EXIT%
