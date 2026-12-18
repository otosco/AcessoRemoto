#requires -Version 5.1
<#
  Acesso Remoto - funcoes compartilhadas (versao, comparacao de versoes, execucao de programas,
  leitura do "Self" do Tailscale, captura de janelas para os prints do README).
  Carregado com ". comum.ps1" pelos outros scripts.
#>
$Script:DirComum    = $PSScriptRoot
$Script:ModoJanela  = $false     # o instalador liga isto quando usa a janela (sem console)
$Script:RepoGitHub  = 'otosco/AcessoRemoto'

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
        $Form.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $Form.Width, $Form.Height)))
        $bmp.Save($Caminho, [Drawing.Imaging.ImageFormat]::Png)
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
    return [pscustomobject]@{ Versao = (([string]$Release.tag_name) -replace '^[vV]', ''); Url = $url }
}
