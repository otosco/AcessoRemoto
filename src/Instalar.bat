@echo off
setlocal
title Acesso Remoto - Instalador
cd /d "%~dp0"

rem O IExpress roda 32 bits no Windows x64: relanca em 64 bits (Sysnative).
if defined PROCESSOR_ARCHITEW6432 (
    "%SystemRoot%\Sysnative\cmd.exe" /c ""%~f0" %*"
    exit /b %errorlevel%
)

set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

rem Auto-eleva (UAC). O processo original espera o elevado terminar (necessario
rem quando o IExpress extrai os arquivos em uma pasta temporaria).
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Pedindo permissao de administrador...
    set "ARGS_ORIG=%*"
    "%PS%" -NoProfile -ExecutionPolicy Bypass -Command "if ($env:ARGS_ORIG) { Start-Process -FilePath '%~f0' -ArgumentList $env:ARGS_ORIG -Verb RunAs -Wait } else { Start-Process -FilePath '%~f0' -Verb RunAs -Wait }"
    exit /b
)

"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0instalar.ps1" %*
echo.
pause
