#requires -Version 5.1
# Gera dist\AcessoRemoto-Setup.exe (IExpress nativo do Windows) e dist\AcessoRemoto.zip.
# Nao depende de nada deste PC: so de PowerShell 5.1 e do iexpress.exe que vem no Windows.
$ErrorActionPreference = 'Stop'
$raiz = $PSScriptRoot
$src  = Join-Path $raiz 'src'
$dist = Join-Path $raiz 'dist'

# Versao unica: src\versao.txt (a mesma que o instalador, o Conectar e o desinstalador mostram)
$arqVersao = Join-Path $src 'versao.txt'
if (-not (Test-Path $arqVersao)) { throw "Nao achei $arqVersao" }
$versao = (Get-Content -LiteralPath $arqVersao -Raw).Trim()
if ($versao -notmatch '^\d+\.\d+\.\d+$') { throw "versao.txt invalida: '$versao' (esperado X.Y.Z)" }

$iexpress = Join-Path $env:SystemRoot 'System32\iexpress.exe'
if (-not (Test-Path $iexpress)) {
    throw "iexpress.exe nao encontrado em $iexpress. O build do instalador precisa do IExpress, que vem com o Windows (use um Windows 10/11 completo ou o runner windows-latest do GitHub)."
}

New-Item -ItemType Directory -Path $dist -Force | Out-Null

# Garante UTF-8 com BOM nos .ps1 (o PowerShell 5.1 precisa disso para acentos)
foreach ($f in Get-ChildItem $src -Filter *.ps1) {
    $b = [IO.File]::ReadAllBytes($f.FullName)
    if (-not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)) {
        $txt = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
        [IO.File]::WriteAllText($f.FullName, $txt, (New-Object Text.UTF8Encoding($true)))
    }
}

# ---- ZIP ----
$zip = Join-Path $dist 'AcessoRemoto.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ar_zip_' + [guid]::NewGuid().ToString('N'))
$pasta = Join-Path $tmp 'AcessoRemoto'
New-Item -ItemType Directory -Path $pasta -Force | Out-Null
Copy-Item (Join-Path $src '*') $pasta -Recurse -Force
foreach ($extra in 'README.md', 'README.pt-BR.md', 'README.es.md', 'LICENSE') {
    Copy-Item (Join-Path $raiz $extra) $pasta -Force -ErrorAction SilentlyContinue
}
Compress-Archive -Path $pasta -DestinationPath $zip -Force
Remove-Item $tmp -Recurse -Force

# ---- EXE (IExpress) ----
$exe = Join-Path $dist 'AcessoRemoto-Setup.exe'
if (Test-Path $exe) { Remove-Item $exe -Force }
$arquivos = @(Get-ChildItem $src -File)
$strings = New-Object System.Collections.ArrayList
$lista   = New-Object System.Collections.ArrayList
for ($i = 0; $i -lt $arquivos.Count; $i++) {
    [void]$strings.Add(('FILE{0}="{1}"' -f $i, $arquivos[$i].Name))
    [void]$lista.Add(('%FILE{0}%=' -f $i))
}
$sed = @"
[Version]
Class=IEXPRESS
SEDVersion=3
[Options]
PackagePurpose=InstallApp
ShowInstallProgramWindow=1
HideExtractAnimation=1
UseLongFileName=1
InsideCompressed=0
CAB_FixedSize=0
CAB_ResvCodeSigning=0
RebootMode=N
InstallPrompt=%InstallPrompt%
DisplayLicense=%DisplayLicense%
FinishMessage=%FinishMessage%
TargetName=%TargetName%
FriendlyName=%FriendlyName%
AppLaunched=%AppLaunched%
PostInstallCmd=%PostInstallCmd%
AdminQuietInstCmd=%AdminQuietInstCmd%
UserQuietInstCmd=%UserQuietInstCmd%
SourceFiles=SourceFiles
[Strings]
InstallPrompt=
DisplayLicense=
FinishMessage=
TargetName=$exe
FriendlyName=Acesso Remoto - Instalador v$versao
AppLaunched=cmd /c Instalar.bat
PostInstallCmd=<None>
AdminQuietInstCmd=
UserQuietInstCmd=
$($strings -join "`r`n")
[SourceFiles]
SourceFiles0=$src\
[SourceFiles0]
$($lista -join "`r`n")
"@
$sedPath = Join-Path ([IO.Path]::GetTempPath()) "AcessoRemoto_$PID.SED"
[IO.File]::WriteAllText($sedPath, $sed, [Text.Encoding]::ASCII)
# O IExpress nao aceita o caminho do .SED entre aspas: se houver espacos, usa o nome curto (8.3).
$sedArg = $sedPath
if ($sedArg -match '\s') { $sedArg = (New-Object -ComObject Scripting.FileSystemObject).GetFile($sedPath).ShortPath }
$p = Start-Process -FilePath $iexpress -ArgumentList "/N /Q $sedArg" -Wait -PassThru -WindowStyle Hidden
Remove-Item $sedPath -Force -ErrorAction SilentlyContinue
if (-not (Test-Path $exe)) { throw "IExpress nao gerou o exe (codigo $($p.ExitCode))." }
Write-Host "Build $versao concluido:" -ForegroundColor Green
Get-ChildItem $dist | ForEach-Object { '{0,-28} {1,10:N0} bytes' -f $_.Name, $_.Length }
