#requires -Version 5.1
# Gera dist\SunMoonDesk-Setup.exe (IExpress nativo do Windows) e dist\SunMoonDesk.zip.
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
$zip = Join-Path $dist 'SunMoonDesk.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('ar_zip_' + [guid]::NewGuid().ToString('N'))
$pasta = Join-Path $tmp 'SunMoonDesk'
New-Item -ItemType Directory -Path $pasta -Force | Out-Null
Copy-Item (Join-Path $src '*') $pasta -Recurse -Force
foreach ($extra in 'README.md', 'README.pt-BR.md', 'README.es.md', 'LICENSE') {
    Copy-Item (Join-Path $raiz $extra) $pasta -Force -ErrorAction SilentlyContinue
}
Compress-Archive -Path $pasta -DestinationPath $zip -Force
Remove-Item $tmp -Recurse -Force

# ---- EXE (IExpress) ----
$exe = Join-Path $dist 'SunMoonDesk-Setup.exe'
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
FriendlyName=SunMoonDesk - Instalador v$versao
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
$sedPath = Join-Path ([IO.Path]::GetTempPath()) "SunMoonDesk_$PID.SED"
[IO.File]::WriteAllText($sedPath, $sed, [Text.Encoding]::ASCII)
# O IExpress nao aceita o caminho do .SED entre aspas: se houver espacos, usa o nome curto (8.3).
$sedArg = $sedPath
if ($sedArg -match '\s') { $sedArg = (New-Object -ComObject Scripting.FileSystemObject).GetFile($sedPath).ShortPath }
$p = Start-Process -FilePath $iexpress -ArgumentList "/N /Q $sedArg" -Wait -PassThru -WindowStyle Hidden
Remove-Item $sedPath -Force -ErrorAction SilentlyContinue
if (-not (Test-Path $exe)) { throw "IExpress nao gerou o exe (codigo $($p.ExitCode))." }

# ---- icone do .exe ----
# O IExpress nao define icone: troca o grupo de icones padrao (ID 3000) do .exe pelo sunmoondesk.ico usando as
# funcoes nativas do Windows (BeginUpdateResource/UpdateResource). Falhou? O .exe continua valido, so sem o icone.
try {
    if (-not ('SmdIconeExe' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.IO; using System.Runtime.InteropServices;
public static class SmdIconeExe {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr BeginUpdateResource(string f, bool del);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool UpdateResource(IntPtr h, IntPtr type, IntPtr name, ushort lang, byte[] data, uint cb);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool EndUpdateResource(IntPtr h, bool discard);
    public static void Aplicar(string exe, string ico, int grupoId, int totalAntigos) {
        byte[] d = File.ReadAllBytes(ico);
        int n = BitConverter.ToUInt16(d, 4);
        IntPtr h = BeginUpdateResource(exe, false);
        if (h == IntPtr.Zero) throw new Exception("BeginUpdateResource falhou: " + Marshal.GetLastWin32Error());
        bool ok = false;
        try {
            byte[] grp = new byte[6 + 14 * n];
            grp[2] = 1; grp[4] = (byte)n;   // GRPICONDIR: reservado 0, tipo 1 (icone), contagem
            for (int i = 0; i < n; i++) {
                int o = 6 + 16 * i;
                int tam = (int)BitConverter.ToUInt32(d, o + 8), off = (int)BitConverter.ToUInt32(d, o + 12);
                byte[] img = new byte[tam]; Array.Copy(d, off, img, 0, tam);
                if (!UpdateResource(h, (IntPtr)3, (IntPtr)(i + 1), 1033, img, (uint)tam)) throw new Exception("UpdateResource(RT_ICON) falhou: " + Marshal.GetLastWin32Error());
                Array.Copy(d, o, grp, 6 + 14 * i, 12);           // largura, altura, cores, reservado, planos, bits, tamanho
                Array.Copy(BitConverter.GetBytes((ushort)(i + 1)), 0, grp, 6 + 14 * i + 12, 2);   // ID do RT_ICON
            }
            if (!UpdateResource(h, (IntPtr)14, (IntPtr)grupoId, 1033, grp, (uint)grp.Length)) throw new Exception("UpdateResource(RT_GROUP_ICON) falhou: " + Marshal.GetLastWin32Error());
            for (int k = n + 1; k <= totalAntigos; k++) UpdateResource(h, (IntPtr)3, (IntPtr)k, 1033, null, 0);   // apaga os icones antigos que sobraram
            ok = true;
        } finally { EndUpdateResource(h, !ok); }
    }
}
'@
    }
    [SmdIconeExe]::Aplicar($exe, (Join-Path $src 'sunmoondesk.ico'), 3000, 13)
    Write-Host 'Icone aplicado ao .exe.' -ForegroundColor DarkGray
} catch { Write-Warning ("Nao consegui aplicar o icone ao .exe (segue sem ele): " + $_.Exception.Message) }

Write-Host "Build $versao concluido:" -ForegroundColor Green
Get-ChildItem $dist | ForEach-Object { '{0,-28} {1,10:N0} bytes' -f $_.Name, $_.Length }
