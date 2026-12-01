@echo off
rem Lanzador de dev-tool (version Python, en migracion desde PowerShell: ver MIGRATION_PYTHON.md).
rem Usa el "py launcher" de Windows si esta instalado; si no, "python".
rem A proposito NO usa powershell.exe -ExecutionPolicy Bypass: ese patron de linea de comando es lo
rem que suele disparar la deteccion de antivirus/EDR corporativo (CrowdStrike, Defender...) que nos
rem bloqueaba antes. Si necesitas un comando que aun no esta migrado, usa dev-tool-ps.cmd.
setlocal
set "DEVTOOL_LAUNCH_LOG=%LOCALAPPDATA%\dev-tool\logs\launch.log"
mkdir "%LOCALAPPDATA%\dev-tool\logs" >nul 2>nul
>>"%DEVTOOL_LAUNCH_LOG%" echo %date% %time% intento (python): dev-tool %* 2>nul

where py >nul 2>nul
if %errorlevel%==0 (set "DEVTOOL_PY=py") else (set "DEVTOOL_PY=python")
%DEVTOOL_PY% "%~dp0dev-tool.py" %*
set "DEVTOOL_EXIT=%errorlevel%"

>>"%DEVTOOL_LAUNCH_LOG%" echo %date% %time% salida (python): exit %DEVTOOL_EXIT% 2>nul
exit /b %DEVTOOL_EXIT%
