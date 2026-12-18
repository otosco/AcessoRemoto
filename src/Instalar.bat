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

rem Padrao: instalador com janela (PowerShell oculto, sem terminal).
rem Com o argumento -SemJanela usa o modo console (terminal visivel).
set "JANELA=Hidden"
echo %* | find /i "SemJanela" >nul && set "JANELA=Normal"

rem Auto-eleva (UAC). O processo original espera o elevado terminar (necessario
rem quando o IExpress extrai os arquivos em uma pasta temporaria, que ele apaga
rem assim que este processo termina).
net session >nul 2>&1
if %errorlevel% neq 0 (
    if /i "%JANELA%"=="Normal" echo Pedindo permissao de administrador...
    set "ARGS_ORIG=%*"
    "%PS%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$ws='%JANELA%'; if ($env:ARGS_ORIG) { Start-Process -FilePath '%~f0' -ArgumentList $env:ARGS_ORIG -Verb RunAs -Wait -WindowStyle $ws } else { Start-Process -FilePath '%~f0' -Verb RunAs -Wait -WindowStyle $ws }"
    exit /b
)

if /i "%JANELA%"=="Normal" (
    "%PS%" -STA -NoProfile -ExecutionPolicy Bypass -File "%~dp0instalar.ps1" %*
    echo.
    pause
) else (
    "%PS%" -STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0instalar.ps1" %* > "%TEMP%\AcessoRemoto-instalar-console.log" 2>&1
)
exit /b %errorlevel%
