#requires -Version 5.1
<#
  SunMoonDesk - funcoes compartilhadas (versao, comparacao de versoes, execucao de programas,
  leitura do "Self" do Tailscale, captura de janelas para os prints do README).
  Carregado com ". comum.ps1" pelos outros scripts. Tambem carrega o tema visual (tema.ps1).
#>
$Script:DirComum    = $PSScriptRoot
$Script:ModoJanela  = $false     # o instalador liga isto quando usa a janela (sem console)
$Script:RepoGitHub  = 'otosco/SunMoonDesk'   # o GitHub redireciona o nome antigo (otosco/AcessoRemoto)
# Nomes aceitos para o instalador na release (o novo e o antigo)
$Script:NomesAssetInstalador = @('SunMoonDesk-Setup.exe', 'AcessoRemoto-Setup.exe')

. (Join-Path $PSScriptRoot 'tema.ps1')

# ------------------------------------------------------------------ versao
# Versao unica: arquivo versao.txt ao lado dos scripts.
function Get-VersaoApp {
    param([string]$Pasta = $Script:DirComum)
    try {
        $f = Join-Path $Pasta 'versao.txt'
        if (Test-Path -LiteralPath $f) {
            $t = (Get-Content -LiteralPath $f -Raw -Encoding UTF8).Trim()
            if ($t -match '^\d+(\.\d+){1,3}$') { return $t }
        }
    } catch { }
    return '0.0.0'
}

# "v1.10.0", "1.2" ou "1.2.0-beta" -> [version] com 4 componentes (ou $null se invalida).
function ConvertTo-VersaoObj {
    param([string]$Texto)
    $s = ([string]$Texto).Trim() -replace '^[vV]', ''
    $s = ($s -split '[-+]')[0]
    if ($s -notmatch '^\d+(\.\d+){0,3}$') { return $null }
    $n = @($s -split '\.' | ForEach-Object { [int]$_ })
    while ($n.Count -lt 4) { $n += 0 }
    return (New-Object Version($n[0], $n[1], $n[2], $n[3]))
}

# -1 (A < B), 0 (iguais ou nao comparaveis), 1 (A > B)
function Compare-Versao {
    param([string]$A, [string]$B)
    $va = ConvertTo-VersaoObj $A; $vb = ConvertTo-VersaoObj $B
    if (-not $va -or -not $vb) { return 0 }
    return [Math]::Sign($va.CompareTo($vb))
}

# $true se a tag remota (ex.: v1.10.0) for maior que a versao local.
function Test-NovaVersao {
    param([string]$TagRemota, [string]$VersaoLocal)
    return ((Compare-Versao $TagRemota $VersaoLocal) -gt 0)
}

# ------------------------------------------------------------------ interface
function Wait-Ui {
    param([int]$Ms)
    $fim = (Get-Date).AddMilliseconds($Ms)
    do {
        try { [System.Windows.Forms.Application]::DoEvents() } catch { }
        Start-Sleep -Milliseconds 40
    } while ((Get-Date) -lt $fim)
}

# Executa um programa nativo SEM congelar a janela (polling + DoEvents).
# -Visivel mostra a saida ao vivo, mas so no modo console (na janela a saida vai para arquivo).
function Invoke-Nativo {
    param([string]$Exe, [string]$Argumentos = '', [int]$TimeoutSeg = 300, [switch]$Visivel)
    $res = [pscustomobject]@{ Codigo = -1; Saida = @(); Expirou = $false }
    $ao = ($Visivel -and -not $Script:ModoJanela)
    $o = $null; $e = $null
    try {
        if ($ao) {
            $p = Start-Process -FilePath $Exe -ArgumentList $Argumentos -NoNewWindow -PassThru
        } else {
            $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
            $p = Start-Process -FilePath $Exe -ArgumentList $Argumentos -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
        }
        $null = $p.Handle
        $fim = (Get-Date).AddSeconds($TimeoutSeg)
        while (-not $p.HasExited -and (Get-Date) -lt $fim) {
            try { [System.Windows.Forms.Application]::DoEvents() } catch { }
            Start-Sleep -Milliseconds 100
        }
        if (-not $p.HasExited) { try { $p.Kill() } catch { }; $res.Expirou = $true }
        else { $p.WaitForExit(); $res.Codigo = $p.ExitCode }
        if (-not $ao) {
            $res.Saida = @(Get-Content -LiteralPath $o -ErrorAction SilentlyContinue) + @(Get-Content -LiteralPath $e -ErrorAction SilentlyContinue)
        }
    } finally { if ($o) { Remove-Item $o, $e -Force -ErrorAction SilentlyContinue } }
    return $res
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Desenha uma janela (mesmo sem estar visivel na tela) num PNG. Usado para os prints do README.
function Save-FormPng {
    param($Form, [string]$Caminho)
    $dir = Split-Path -Parent $Caminho
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $Form.StartPosition = 'Manual'
    $Form.ShowInTaskbar = $false
    $Form.TopMost = $false
    $Form.Location = New-Object Drawing.Point(-6000, 100)    # fora da area visivel
    $Form.Show()
    for ($i = 0; $i -lt 6; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 60 }
    $bmp = New-Object Drawing.Bitmap($Form.Width, $Form.Height)
    try {
        # PrintWindow(PW_RENDERFULLCONTENT) traz a barra de titulo escura do DWM; se falhar, DrawToBitmap (barra clara)
        $ok = $false
        try {
            if (-not ('SmdCaptura' -as [type])) {
                Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class SmdCaptura { [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags); [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, int[] v, int size); }'
            }
            $g = [Drawing.Graphics]::FromImage($bmp)
            try { $hdc = $g.GetHdc(); try { $ok = [SmdCaptura]::PrintWindow($Form.Handle, $hdc, 2) } finally { $g.ReleaseHdc($hdc) } } finally { $g.Dispose() }
        } catch { $ok = $false }
        if (-not $ok) { $Form.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $Form.Width, $Form.Height))) }
        $final = $bmp
        if ($ok) {
            # corta as bordas invisiveis do DWM (sombra/redimensionamento) para ficar so a janela visivel
            try {
                $v = New-Object int[] 4
                if (([SmdCaptura]::DwmGetWindowAttribute($Form.Handle, 9, $v, 16)) -eq 0) {
                    $l = $v[0] - $Form.Left; $tp = $v[1] - $Form.Top; $w = $v[2] - $v[0]; $h = $v[3] - $v[1]
                    if ($l -ge 0 -and $tp -ge 0 -and $w -gt 100 -and $h -gt 100 -and ($l + $w) -le $bmp.Width -and ($tp + $h) -le $bmp.Height) {
                        $final = $bmp.Clone((New-Object Drawing.Rectangle($l, $tp, $w, $h)), $bmp.PixelFormat)
                    }
                }
            } catch { $final = $bmp }
        }
        try { $final.Save($Caminho, [Drawing.Imaging.ImageFormat]::Png) } finally { if ($final -ne $bmp) { $final.Dispose() } }
    } finally { $bmp.Dispose() }
    $Form.Hide()
}

# Todos os textos visiveis de uma janela (recursivo). Usado pelo teste de "prints sem dados reais".
function Get-TextosForm {
    param($Controle)
    $r = @()
    if ($Controle.Text) { $r += [string]$Controle.Text }
    foreach ($c in $Controle.Controls) { $r += @(Get-TextosForm $c) }
    return $r
}

# ------------------------------------------------------------------ Tailscale ("este PC")
# Le Self do JSON de "tailscale status --json". Retorna Nome, IP (IPv4 100.x), Dns, Completo "nome (IP)".
function Get-SelfTailscale {
    param($Status)
    $r = [pscustomobject]@{ Nome = $null; IP = $null; Dns = $null; Completo = $null }
    try {
        if ($Status -is [string]) { $Status = $Status | ConvertFrom-Json }
        if ($Status -and $Status.Self) {
            $r.IP = @($Status.Self.TailscaleIPs) | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' } | Select-Object -First 1
            $r.Dns = ([string]$Status.Self.DNSName).TrimEnd('.')
            $r.Nome = if ($Status.Self.HostName) { [string]$Status.Self.HostName } elseif ($r.Dns) { ($r.Dns -split '\.')[0] } else { $null }
            if ($r.Nome -and $r.IP) { $r.Completo = '{0} ({1})' -f $r.Nome, $r.IP }
            elseif ($r.Nome) { $r.Completo = $r.Nome }
            elseif ($r.IP) { $r.Completo = [string]$r.IP }
        }
    } catch { }
    return $r
}

function Get-TailscaleExe {
    foreach ($c in @((Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'), (Join-Path ${env:ProgramFiles(x86)} 'Tailscale\tailscale.exe'))) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    $cmd = Get-Command tailscale -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

# Texto do aviso de atualizacao a partir do JSON de /releases/latest. $null se nao ha versao nova.
function Get-AvisoAtualizacao {
    param($Release, [string]$VersaoLocal)
    if (-not $Release -or -not $Release.tag_name) { return $null }
    if (-not (Test-NovaVersao -TagRemota ([string]$Release.tag_name) -VersaoLocal $VersaoLocal)) { return $null }
    $url = [string]$Release.html_url
    if ($url -notmatch '^https://github\.com/') { $url = "https://github.com/$Script:RepoGitHub/releases/latest" }
    return [pscustomobject]@{ Versao = (([string]$Release.tag_name) -replace '^[vV]', ''); Url = $url; Asset = (Get-AssetInstalador $Release) }
}

# URL do instalador na release (SunMoonDesk-Setup.exe ou, nas releases antigas, AcessoRemoto-Setup.exe).
# $null se a release nao tiver o asset ou se a URL nao for do github.com.
function Get-AssetInstalador {
    param($Release)
    if (-not $Release) { return $null }
    foreach ($nome in $Script:NomesAssetInstalador) {
        foreach ($a in @($Release.assets)) {
            if ($a -and [string]$a.name -eq $nome -and [string]$a.browser_download_url -match '^https://github\.com/') { return [string]$a.browser_download_url }
        }
    }
    return $null
}
