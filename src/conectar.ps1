#requires -Version 5.1
<#
  Conectar a outro PC (v1.1.0) - escolhe o PC, digita a senha de acesso (uma vez) e conecta (Moonlight -> Sunshine).
  Parâmetros:
    -TesteSemJanela   monta o formulário e descarta (teste)
    -SomenteFuncoes   só carrega as funções (teste)
#>
param(
    [switch]$TesteSemJanela,
    [switch]$SomenteFuncoes
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Script:PastaDados   = Join-Path $env:APPDATA 'AcessoRemoto'
$Script:ArqHistorico = Join-Path $Script:PastaDados 'historico.json'
$Script:ArqSenhas    = Join-Path $Script:PastaDados 'senhas.dat'
$Script:Versao       = '1.1.0'
$Script:PortaPainel  = 47990
$Script:PortaHttp    = 47989
$Script:OpcoesRes    = @('Nativa do cliente', '1920x1080', '2560x1440')
$Script:OpcoesFps    = @('60', '120')
$Script:Mapa         = @{}   # texto exibido -> valor (IP) a usar

# ------------------------------------------------------------ utilitários
function Invoke-Capturar {
    # Roda um programa capturando saída/erro, com tempo limite (funciona para GUI como o Moonlight).
    param([string]$Exe, [string]$Argumentos = '', [int]$TimeoutSeg = 30)
    $res = [pscustomobject]@{ Codigo = -1; Saida = ''; Expirou = $false }
    $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList $Argumentos -WindowStyle Hidden -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
        $null = $p.Handle
        $fim = (Get-Date).AddSeconds($TimeoutSeg)
        while (-not $p.HasExited -and (Get-Date) -lt $fim) {
            Start-Sleep -Milliseconds 150
            try { [System.Windows.Forms.Application]::DoEvents() } catch { }
        }
        if (-not $p.HasExited) { try { $p.Kill() } catch { }; $res.Expirou = $true }
        else { $p.WaitForExit(); $res.Codigo = $p.ExitCode }
        $res.Saida = ((Get-Content -LiteralPath $o -ErrorAction SilentlyContinue) + (Get-Content -LiteralPath $e -ErrorAction SilentlyContinue)) -join "`n"
    } finally { Remove-Item $o, $e -Force -ErrorAction SilentlyContinue }
    return $res
}

function Get-TailscaleExe {
    foreach ($c in @((Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'), (Join-Path ${env:ProgramFiles(x86)} 'Tailscale\tailscale.exe'))) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    $cmd = Get-Command tailscale -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

# Converte o JSON de "tailscale status --json" em objeto simples.
# Estado: Running | NeedsLogin | Stopped | ... | Indisponivel (JSON ilegível)
function ConvertFrom-TailscaleStatus {
    param([string]$Json)
    $vazio = [pscustomobject]@{ Estado = 'Indisponivel'; Peers = @(); NomeEsteMicro = $null }
    if ([string]::IsNullOrWhiteSpace($Json)) { return $vazio }
    try { $o = $Json | ConvertFrom-Json } catch { return $vazio }
    $peers = @()
    if ($o.Peer) {
        foreach ($prop in $o.Peer.PSObject.Properties) {
            $p = $prop.Value
            $ip = @($p.TailscaleIPs) | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' } | Select-Object -First 1
            $dns = ([string]$p.DNSName).TrimEnd('.')
            $nome = if ($p.HostName) { [string]$p.HostName } else { $dns }
            $valor = if ($ip) { $ip } else { $dns }
            if (-not $valor) { continue }
            $on = ($p.Online -eq $true)
            $peers += [pscustomobject]@{
                HostName = $nome; IP = $ip; Valor = $valor; Online = $on
                Texto = ('{0}  —  {1}  —  {2}' -f $nome, $(if ($ip) { $ip } else { $dns }), $(if ($on) { 'online' } else { 'offline' }))
            }
        }
    }
    $peers = @($peers | Sort-Object @{ Expression = { -not $_.Online } }, HostName)
    return [pscustomobject]@{ Estado = [string]$o.BackendState; Peers = $peers; NomeEsteMicro = [string]$o.Self.HostName }
}

function Get-TailscaleStatus {
    $exe = Get-TailscaleExe
    if (-not $exe) { return [pscustomobject]@{ Estado = 'NaoInstalado'; Peers = @(); NomeEsteMicro = $null } }
    $r = Invoke-Capturar -Exe $exe -Argumentos 'status --json' -TimeoutSeg 15
    if ($r.Expirou -or [string]::IsNullOrWhiteSpace($r.Saida) -or $r.Saida.TrimStart()[0] -ne '{') {
        return [pscustomobject]@{ Estado = 'Parado'; Peers = @(); NomeEsteMicro = $null }
    }
    return ConvertFrom-TailscaleStatus -Json $r.Saida
}

# ------------------------------------------------------------ histórico
function Get-Historico {
    $h = [pscustomobject]@{ Hosts = @(); Resolucao = $Script:OpcoesRes[0]; Fps = '60'; Ultimo = '' }
    try {
        if (Test-Path -LiteralPath $Script:ArqHistorico) {
            $j = Get-Content -LiteralPath $Script:ArqHistorico -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.Hosts) { $h.Hosts = @($j.Hosts | ForEach-Object { [string]$_ }) }
            if ($j.Resolucao -and ($Script:OpcoesRes -contains [string]$j.Resolucao)) { $h.Resolucao = [string]$j.Resolucao }
            if ($j.Fps -and ($Script:OpcoesFps -contains [string]$j.Fps)) { $h.Fps = [string]$j.Fps }
            if ($j.Ultimo) { $h.Ultimo = [string]$j.Ultimo }
        }
    } catch { }
    return $h
}

function Save-Historico {
    param([string]$HostNovo, [string]$Resolucao, [string]$Fps)
    try {
        $h = Get-Historico
        $lista = @($HostNovo) + @($h.Hosts | Where-Object { $_ -ne $HostNovo })
        $obj = [ordered]@{ Hosts = @($lista | Select-Object -First 15); Resolucao = $Resolucao; Fps = $Fps; Ultimo = $HostNovo }
        if (-not (Test-Path $Script:PastaDados)) { New-Item -ItemType Directory -Path $Script:PastaDados -Force | Out-Null }
        [IO.File]::WriteAllText($Script:ArqHistorico, ($obj | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false)))
    } catch { }
}

# ------------------------------------------------------------ Moonlight
function Find-Moonlight {
    $fixos = @(
        (Join-Path $env:ProgramFiles 'Moonlight Game Streaming\Moonlight.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Moonlight Game Streaming\Moonlight.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Moonlight Game Streaming\Moonlight.exe')
    )
    foreach ($c in $fixos) { if ($c -and (Test-Path $c)) { return $c } }
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
        if (-not $base -or -not (Test-Path $base)) { continue }
        $f = Get-ChildItem -Path $base -Filter 'Moonlight.exe' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { return $f.FullName }
    }
    return $null
}

# Lê as opções reais de "Moonlight.exe stream --help".
function Get-MoonlightOpcoes {
    param([string]$Exe)
    $r = Invoke-Capturar -Exe $Exe -Argumentos 'stream --help' -TimeoutSeg 20
    $achadas = [regex]::Matches($r.Saida, '(?<![\w-])--[A-Za-z0-9][A-Za-z0-9-]*') | ForEach-Object { $_.Value } | Sort-Object -Unique
    return @($achadas)
}

function Get-ResolucaoNativa {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        return ('{0}x{1}' -f $b.Width, $b.Height)
    } catch { return '1920x1080' }
}

# Monta os argumentos de "stream" só com opções que existem na CLI instalada.
function Get-MoonlightStreamArgs {
    param([string]$HostAlvo, [string]$App = 'Desktop', [string]$Resolucao, [string]$Fps, [string[]]$Opcoes, [string]$ResNativa = '1920x1080')
    $a = @('stream', ('"{0}"' -f $HostAlvo), ('"{0}"' -f $App))
    $res = if ($Resolucao -match '^\d+x\d+$') { $Resolucao } else { $ResNativa }
    if ($Opcoes -contains '--resolution') { $a += @('--resolution', $res) }
    else {
        $atalho = @{ '1280x720' = '--720'; '1920x1080' = '--1080'; '2560x1440' = '--1440'; '3840x2160' = '--4K' }[$res]
        if ($atalho -and ($Opcoes -contains $atalho)) { $a += $atalho }
    }
    if ($Fps -and ($Opcoes -contains '--fps')) { $a += @('--fps', $Fps) }
    if ($Opcoes -contains '--absolute-mouse') { $a += '--absolute-mouse' }
    return ($a -join ' ')
}

function Test-HostAlcancavel {
    param([string]$HostAlvo, [int]$Porta = 47989, [int]$TimeoutMs = 4000)
    $c = New-Object Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect($HostAlvo, $Porta, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $c.EndConnect($ar)
        return $c.Connected
    } catch { return $false } finally { $c.Close() }
}

function Test-AlvoTailscale {
    param([string]$HostAlvo)
    if ($HostAlvo -match '^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+$') { return $true }
    if ($HostAlvo -match '\.ts\.net$') { return $true }
    if ($HostAlvo -notmatch '[.:]') { return $true }   # nome curto (MagicDNS)
    return $false
}

function Test-MoonlightPareado {
    param([string]$Exe, [string]$HostAlvo)
    $r = Invoke-Capturar -Exe $Exe -Argumentos ('list "{0}"' -f $HostAlvo) -TimeoutSeg 25
    if ($r.Expirou) { return $false }
    if ($r.Codigo -ne 0) { return $false }
    if ($r.Saida -match '(?i)not paired|n[aã]o pareado|pair') { if ($r.Saida -match '(?i)not paired|n[aã]o pareado') { return $false } }
    return $true
}

# ------------------------------------------------------------ painel Sunshine (PIN)
function Write-LogConectar {
    # Log de diagnóstico do pareamento: %LOCALAPPDATA%\AcessoRemoto\conectar.log (nunca grava senha).
    param([string]$Texto)
    try {
        $d = Join-Path $env:LOCALAPPDATA 'AcessoRemoto'
        if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force $d | Out-Null }
        $f = Join-Path $d 'conectar.log'
        if ((Test-Path $f) -and (Get-Item $f).Length -gt 1MB) { Remove-Item $f -Force }
        Add-Content -LiteralPath $f -Value ("{0}  {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Texto) -Encoding UTF8
    } catch { }
}

function Enable-SslIgnorar {
    if (-not ('AcessoRemotoSsl' -as [type])) {
        Add-Type -TypeDefinition @'
using System.Net;
public static class AcessoRemotoSsl {
    public static void Ativar() {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
        ServicePointManager.ServerCertificateValidationCallback = delegate { return true; };
    }
}
'@
    }
    [AcessoRemotoSsl]::Ativar()
}

function Get-ArqLogConectar { return (Join-Path (Join-Path $env:LOCALAPPDATA 'AcessoRemoto') 'conectar.log') }

# ------------------------------------------------------------ senhas lembradas (DPAPI, usuário atual)
# Arquivo: JSON { "<host em minúsculas>": "<base64 do DPAPI de 'usuario<TAB>senha'>" }
function Read-SenhasArquivo {
    param([string]$Arquivo)
    $mapa = [ordered]@{}
    try {
        if (Test-Path -LiteralPath $Arquivo) {
            $j = Get-Content -LiteralPath $Arquivo -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j) { foreach ($p in $j.PSObject.Properties) { $mapa[[string]$p.Name] = [string]$p.Value } }
        }
    } catch { }
    return $mapa
}

function Write-SenhasArquivo {
    param([string]$Arquivo, $Mapa)
    $dir = Split-Path -Parent $Arquivo
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = if ($Mapa.Count -eq 0) { '{}' } else { $Mapa | ConvertTo-Json -Depth 3 }
    [IO.File]::WriteAllText($Arquivo, $json, (New-Object Text.UTF8Encoding($false)))
}

function Save-SenhaLembrada {
    param([string]$HostAlvo, [string]$Usuario, [string]$Senha, [string]$Arquivo = $Script:ArqSenhas)
    try {
        Add-Type -AssemblyName System.Security
        $bytes = [Text.Encoding]::UTF8.GetBytes("$Usuario`t$Senha")
        $prot = [Security.Cryptography.ProtectedData]::Protect($bytes, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
        $mapa = Read-SenhasArquivo -Arquivo $Arquivo
        $mapa[$HostAlvo.ToLowerInvariant()] = [Convert]::ToBase64String($prot)
        Write-SenhasArquivo -Arquivo $Arquivo -Mapa $mapa
        return $true
    } catch { Write-LogConectar ("nao consegui guardar a senha lembrada: " + $_.Exception.Message); return $false }
}

function Get-SenhaLembrada {
    # Retorna @{Usuario;Senha;Lembrar=$true} ou $null.
    param([string]$HostAlvo, [string]$Arquivo = $Script:ArqSenhas)
    try {
        Add-Type -AssemblyName System.Security
        $mapa = Read-SenhasArquivo -Arquivo $Arquivo
        $k = $HostAlvo.ToLowerInvariant()
        if (-not $mapa.Contains($k)) { return $null }
        $bytes = [Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($mapa[$k]), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
        $txt = [Text.Encoding]::UTF8.GetString($bytes)
        $i = $txt.IndexOf("`t")
        if ($i -lt 1) { return $null }
        return @{ Usuario = $txt.Substring(0, $i); Senha = $txt.Substring($i + 1); Lembrar = $true }
    } catch { return $null }
}

function Remove-SenhaLembrada {
    param([string]$HostAlvo, [string]$Arquivo = $Script:ArqSenhas)
    try {
        $mapa = Read-SenhasArquivo -Arquivo $Arquivo
        $k = $HostAlvo.ToLowerInvariant()
        if ($mapa.Contains($k)) { $mapa.Remove($k); Write-SenhasArquivo -Arquivo $Arquivo -Mapa $mapa }
    } catch { }
}

# ------------------------------------------------------------ pedidos de pareamento
function ConvertTo-IpSimples {
    param([string]$Ip)
    return ($Ip -replace '^::ffff:', '').Trim()
}

# Escolhe o pedido pendente: o cujo address e um IP local deste PC; senao, o unico pedido; senao $null.
function Select-PedidoPendente {
    param($Pedidos, [string[]]$MeusIps)
    $lista = @($Pedidos | Where-Object { $_ })
    if ($lista.Count -eq 0) { return $null }
    $meus = @($MeusIps | ForEach-Object { ConvertTo-IpSimples $_ })
    $m = $lista | Where-Object { $meus -contains (ConvertTo-IpSimples ([string]$_.address)) } | Select-Object -Last 1
    if ($m) { return $m }
    if ($lista.Count -eq 1) { return $lista[0] }
    return $null
}

function Get-MeusIps {
    return @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.IPAddress })
}

function New-CabecalhoBasic {
    param([string]$Usuario, [string]$Senha)
    $basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${Usuario}:${Senha}"))
    return @{ Authorization = "Basic $basic" }
}

# GET /api/pin. Estado: ok | senha (HTTP 401) | semlista (Sunshine antigo) | erro
function Get-PedidosPin {
    param([string]$HostAlvo, [string]$Usuario, [string]$Senha, [int]$TimeoutSeg = 8)
    $res = [pscustomobject]@{ Estado = 'erro'; Pedidos = @(); Detalhe = '' }
    try {
        Enable-SslIgnorar
        $uri = "https://${HostAlvo}:{0}/api/pin" -f $Script:PortaPainel
        $lista = Invoke-RestMethod -Method Get -Uri $uri -Headers (New-CabecalhoBasic $Usuario $Senha) -TimeoutSec $TimeoutSeg
        if ($null -ne $lista -and ($lista.PSObject.Properties.Name -contains 'pairings')) {
            $res.Estado = 'ok'; $res.Pedidos = @($lista.pairings)
        } else { $res.Estado = 'semlista' }
    } catch {
        $cod = 0; try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
        if ($cod -eq 401) { $res.Estado = 'senha'; $res.Detalhe = 'HTTP 401' }
        else { $res.Estado = 'erro'; $res.Detalhe = ("HTTP {0}: {1}" -f $cod, $_.Exception.Message) }
    }
    return $res
}

# POST /api/pin. PairingId vazio = Sunshine antigo.
function Send-PinSunshine {
    param([string]$HostAlvo, [string]$Pin, [string]$Usuario, [string]$Senha, [string]$NomeMicro, [string]$PairingId = '')
    try {
        Enable-SslIgnorar
        $uri = "https://${HostAlvo}:{0}/api/pin" -f $Script:PortaPainel
        $dados = [ordered]@{ pin = $Pin; name = $NomeMicro }
        if ($PairingId) { $dados['pairing_id'] = $PairingId }
        $corpo = $dados | ConvertTo-Json -Compress
        Write-LogConectar ("POST /api/pin: " + $corpo)
        $resp = Invoke-RestMethod -Method Post -Uri $uri -Headers (New-CabecalhoBasic $Usuario $Senha) -ContentType 'application/json' -Body $corpo -TimeoutSec 15
        Write-LogConectar ("resposta do POST: " + ($resp | ConvertTo-Json -Compress -Depth 4))
        if ($resp.status -eq $true) { return [pscustomobject]@{ Ok = $true; Erro = ''; Senha = $false } }
        return [pscustomobject]@{ Ok = $false; Erro = 'O Sunshine do outro PC recusou o PIN.'; Senha = $false }
    } catch {
        $cod = 0; try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
        Write-LogConectar ("erro no POST /api/pin (HTTP {0}): {1} {2}" -f $cod, $_.Exception.Message, $_.ErrorDetails.Message)
        return [pscustomobject]@{ Ok = $false; Erro = $_.Exception.Message; Senha = ($cod -eq 401) }
    }
}

# ------------------------------------------------------------ diálogos
function Show-Credenciais {
    # Retorna @{Usuario;Senha;Lembrar} ou $null (cancelou). Usuario padrão: acesso.
    param([string]$HostAlvo, [string]$Aviso = '')
    $f = New-Object System.Windows.Forms.Form
    $f.Text = "Senha de acesso de $HostAlvo"
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(420, 220); $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.TopMost = $true
    $l = New-Object System.Windows.Forms.Label
    $l.Text = "Digite a senha de acesso do PC $HostAlvo (a que foi escolhida ao instalar o pacote nele)."
    $l.SetBounds(16, 12, 388, 44)
    $la = New-Object System.Windows.Forms.Label; $la.ForeColor = [Drawing.Color]::FromArgb(190, 30, 45); $la.Text = $Aviso; $la.SetBounds(16, 58, 388, 22)
    $lu = New-Object System.Windows.Forms.Label; $lu.Text = 'Usuário'; $lu.SetBounds(16, 90, 100, 22); $lu.Visible = $false
    $tu = New-Object System.Windows.Forms.TextBox; $tu.SetBounds(120, 87, 284, 26); $tu.Text = 'acesso'; $tu.Visible = $false
    $ls = New-Object System.Windows.Forms.Label; $ls.Text = 'Senha de acesso'; $ls.SetBounds(16, 90, 100, 22)
    $ts = New-Object System.Windows.Forms.TextBox; $ts.SetBounds(120, 87, 284, 26); $ts.UseSystemPasswordChar = $true
    $lem = New-Object System.Windows.Forms.CheckBox; $lem.Text = 'Lembrar neste PC'; $lem.Checked = $true; $lem.SetBounds(120, 120, 284, 24)
    $lk = New-Object System.Windows.Forms.LinkLabel; $lk.Text = 'usar outro usuário'; $lk.Font = New-Object Drawing.Font('Segoe UI', 8.5); $lk.SetBounds(16, 176, 130, 20)
    $ok = New-Object System.Windows.Forms.Button; $ok.Text = 'Conectar'; $ok.SetBounds(228, 168, 84, 32); $ok.DialogResult = 'OK'
    $ca = New-Object System.Windows.Forms.Button; $ca.Text = 'Cancelar'; $ca.SetBounds(320, 168, 84, 32); $ca.DialogResult = 'Cancel'
    $f.Controls.AddRange(@($l, $la, $lu, $tu, $ls, $ts, $lem, $lk, $ok, $ca))
    $f.AcceptButton = $ok; $f.CancelButton = $ca
    $lk.Add_LinkClicked({
        $lu.Visible = $true; $tu.Visible = $true
        $lu.Top = 90; $tu.Top = 87; $ls.Top = 124; $ts.Top = 121; $lem.Top = 152; $lk.Visible = $false
        $f.ClientSize = New-Object Drawing.Size(420, 220); $ok.Top = 180; $ca.Top = 180
        $tu.Focus() | Out-Null
    }.GetNewClosure())
    $f.Add_Shown({ $ts.Focus() | Out-Null }.GetNewClosure())
    $d = $f.ShowDialog()
    $res = $null
    if ($d -eq 'OK' -and $ts.Text -and $tu.Text) { $res = @{ Usuario = $tu.Text.Trim(); Senha = $ts.Text; Lembrar = [bool]$lem.Checked } }
    $f.Dispose()
    return $res
}

function Wait-Processo {
    param($Proc, [int]$TimeoutSeg, [scriptblock]$Cancelado = { $false })
    $fim = (Get-Date).AddSeconds($TimeoutSeg)
    while (-not $Proc.HasExited -and (Get-Date) -lt $fim) {
        Start-Sleep -Milliseconds 200
        [System.Windows.Forms.Application]::DoEvents()
        if (& $Cancelado) { break }
    }
    return $Proc.HasExited
}

function Wait-ComDoEvents {
    param([int]$Ms)
    $fim = (Get-Date).AddMilliseconds($Ms)
    while ((Get-Date) -lt $fim) { Start-Sleep -Milliseconds 100; try { [System.Windows.Forms.Application]::DoEvents() } catch { } }
}

# ------------------------------------------------------------ pareamento
function Start-ParMoonlight {
    param([string]$Exe, [string]$HostAlvo, [string]$Pin)
    $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
    $p = Start-Process -FilePath $Exe -ArgumentList ('pair "{0}" --pin {1}' -f $HostAlvo, $Pin) -WindowStyle Hidden -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
    $null = $p.Handle
    Write-LogConectar ("Moonlight pair iniciado (pid {0})" -f $p.Id)
    return [pscustomobject]@{ Proc = $p; Out = $o; Err = $e }
}

function Get-SaidaPar {
    param($Par)
    try { return ((@(Get-Content -LiteralPath $Par.Out -ErrorAction SilentlyContinue) + @(Get-Content -LiteralPath $Par.Err -ErrorAction SilentlyContinue)) | Where-Object { $_ } | Select-Object -Last 12) -join ' || ' } catch { return '' }
}

function Stop-ParMoonlight {
    param($Par)
    if (-not $Par) { return }
    try { if (-not $Par.Proc.HasExited) { $Par.Proc.Kill() } } catch { }
    Remove-Item $Par.Out, $Par.Err -Force -ErrorAction SilentlyContinue
}

# Retorna @{Ok; Erro}. Erro vazio quando o usuário cancelou.
function Invoke-Pareamento {
    param([string]$Exe, [string]$HostAlvo, [scriptblock]$Status)
    $falha = { param($m) Write-LogConectar ("FALHA: " + $m); [pscustomobject]@{ Ok = $false; Erro = $m } }
    $pin = '{0:D4}' -f (Get-Random -Minimum 0 -Maximum 10000)
    Write-LogConectar ("=== pareamento com {0} (inicio)" -f $HostAlvo)

    # 1) senha: a lembrada ou a digitada; valida antes de mexer no Moonlight
    $cred = Get-SenhaLembrada -HostAlvo $HostAlvo
    $lembrada = ($null -ne $cred)
    Write-LogConectar ("senha lembrada para este host: {0}" -f $lembrada)
    $aviso = ''
    $g = $null
    for ($t = 0; $t -lt 4; $t++) {
        if (-not $cred) {
            $cred = Show-Credenciais -HostAlvo $HostAlvo -Aviso $aviso
            if ($null -eq $cred) { Write-LogConectar 'usuario cancelou'; return [pscustomobject]@{ Ok = $false; Erro = '' } }
            $lembrada = $false
        }
        & $Status 'Verificando a senha de acesso...'
        $g = Get-PedidosPin -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha
        Write-LogConectar ("verificacao da senha: usuario={0} estado={1} {2}" -f $cred.Usuario, $g.Estado, $g.Detalhe)
        if ($g.Estado -eq 'senha') {
            if ($lembrada) { Remove-SenhaLembrada -HostAlvo $HostAlvo; Write-LogConectar 'senha lembrada apagada (401)' }
            $aviso = 'Senha incorreta. Tente de novo.'; $cred = $null; continue
        }
        break
    }
    if (-not $cred) { return (& $falha 'Senha incorreta.') }
    if ($g.Estado -eq 'erro') { return (& $falha ("Não consegui falar com o painel do Sunshine de $HostAlvo (porta $($Script:PortaPainel)): " + $g.Detalhe)) }

    # 2) inicia o pair e espera o pedido aparecer no host
    $par = $null
    try {
        & $Status 'Pedindo o pareamento ao outro PC...'
        $par = Start-ParMoonlight -Exe $Exe -HostAlvo $HostAlvo -Pin $pin
        $reinicios = 0; $alvo = $null; $semLista = ($g.Estado -eq 'semlista'); $n = 0
        $limite = (Get-Date).AddSeconds(30)
        $meus = Get-MeusIps
        Write-LogConectar ("meus IPs: " + ($meus -join ','))
        while (-not $alvo -and -not $semLista) {
            if ((Get-Date) -gt $limite) { return (& $falha 'O pedido de pareamento não apareceu no Sunshine do outro PC em 30 segundos.') }
            if ($par.Proc.HasExited) {
                $cod = $par.Proc.ExitCode
                Write-LogConectar ("pair saiu antes do PIN (codigo {0}): {1}" -f $cod, (Get-SaidaPar $par))
                if ($reinicios -ge 1) { return (& $falha ("O Moonlight encerrou o pedido de pareamento (código $cod).")) }
                $reinicios++
                Stop-ParMoonlight $par
                $par = Start-ParMoonlight -Exe $Exe -HostAlvo $HostAlvo -Pin $pin
                $limite = (Get-Date).AddSeconds(30)
                continue
            }
            $n++
            $g = Get-PedidosPin -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha
            Write-LogConectar ("polling {0}: estado={1} pedidos={2} enderecos=[{3}] {4}" -f $n, $g.Estado, @($g.Pedidos).Count, ((@($g.Pedidos) | ForEach-Object { $_.address }) -join ','), $g.Detalhe)
            if ($g.Estado -eq 'senha') { Remove-SenhaLembrada -HostAlvo $HostAlvo; return (& $falha 'Senha incorreta.') }
            if ($g.Estado -eq 'semlista') { $semLista = $true; break }
            if ($g.Estado -eq 'ok') { $alvo = Select-PedidoPendente -Pedidos $g.Pedidos -MeusIps $meus; if ($alvo) { break } }
            Wait-ComDoEvents 1000
        }
        if ($semLista) { Write-LogConectar 'host sem lista de pedidos (Sunshine antigo): POST sem pairing_id'; Wait-ComDoEvents 2000 }

        # 3) envia o PIN
        & $Status 'Enviando o PIN ao outro PC...'
        $idPedido = if ($alvo) { [string]$alvo.id } else { '' }
        $r = Send-PinSunshine -HostAlvo $HostAlvo -Pin $pin -Usuario $cred.Usuario -Senha $cred.Senha -NomeMicro $env:COMPUTERNAME -PairingId $idPedido
        if (-not $r.Ok) {
            if ($r.Senha) { Remove-SenhaLembrada -HostAlvo $HostAlvo; return (& $falha 'Senha incorreta.') }
            return (& $falha $r.Erro)
        }
        if ($cred.Lembrar -and -not $lembrada) { [void](Save-SenhaLembrada -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha) }

        # 4) espera o Moonlight confirmar
        & $Status 'Finalizando o pareamento...'
        $terminou = Wait-Processo -Proc $par.Proc -TimeoutSeg 30
        if (-not $terminou) { return (& $falha 'O Moonlight não confirmou o pareamento em 30 segundos.') }
        $cod = $par.Proc.ExitCode
        Write-LogConectar ("Moonlight pair terminou: codigo {0}; saida: {1}" -f $cod, (Get-SaidaPar $par))
        if ($cod -ne 0) { return (& $falha ("O Moonlight não conseguiu parear (código $cod).")) }
        return [pscustomobject]@{ Ok = $true; Erro = '' }
    } finally { Stop-ParMoonlight $par }
}

# ------------------------------------------------------------ janela
function New-JanelaConectar {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    if (-not ('AcessoRemotoDpi' -as [type])) {
        Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class AcessoRemotoDpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
    }
    try { [void][AcessoRemotoDpi]::SetProcessDPIAware() } catch { }
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $azul = [Drawing.Color]::FromArgb(31, 111, 235)
    $fonte = New-Object Drawing.Font('Segoe UI', 10)
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Conectar a outro PC'
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedSingle'; $f.MaximizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(520, 440); $f.Font = $fonte
    $f.BackColor = [Drawing.Color]::FromArgb(246, 248, 250)

    $topo = New-Object System.Windows.Forms.Panel; $topo.Dock = 'Top'; $topo.Height = 74; $topo.BackColor = $azul
    $t1 = New-Object System.Windows.Forms.Label; $t1.Text = 'Conectar a outro PC'; $t1.ForeColor = 'White'
    $t1.Font = New-Object Drawing.Font('Segoe UI Semibold', 17); $t1.SetBounds(20, 10, 480, 34)
    $t2 = New-Object System.Windows.Forms.Label; $t2.Text = 'Acesso remoto seguro via Tailscale'; $t2.ForeColor = [Drawing.Color]::FromArgb(220, 232, 255)
    $t2.SetBounds(22, 44, 480, 22)
    $topo.Controls.AddRange(@($t1, $t2))

    $lh = New-Object System.Windows.Forms.Label; $lh.Text = 'PC de destino'; $lh.SetBounds(24, 92, 300, 22)
    $cbHost = New-Object System.Windows.Forms.ComboBox; $cbHost.DropDownStyle = 'DropDown'; $cbHost.SetBounds(24, 116, 380, 28)
    $btAtu = New-Object System.Windows.Forms.Button; $btAtu.Text = 'Atualizar'; $btAtu.SetBounds(414, 114, 82, 30); $btAtu.FlatStyle = 'System'
    $dica = New-Object System.Windows.Forms.Label; $dica.ForeColor = [Drawing.Color]::Gray
    $dica.Text = 'Escolha na lista ou digite o nome / IP Tailscale (100.x.x.x) do outro PC.'; $dica.SetBounds(24, 148, 480, 22)

    $lr = New-Object System.Windows.Forms.Label; $lr.Text = 'Resolução'; $lr.SetBounds(24, 186, 220, 22)
    $cbRes = New-Object System.Windows.Forms.ComboBox; $cbRes.DropDownStyle = 'DropDownList'; $cbRes.SetBounds(24, 210, 232, 28)
    [void]$cbRes.Items.AddRange($Script:OpcoesRes)
    $lf = New-Object System.Windows.Forms.Label; $lf.Text = 'Quadros por segundo (FPS)'; $lf.SetBounds(276, 186, 220, 22)
    $cbFps = New-Object System.Windows.Forms.ComboBox; $cbFps.DropDownStyle = 'DropDownList'; $cbFps.SetBounds(276, 210, 220, 28)
    [void]$cbFps.Items.AddRange($Script:OpcoesFps)

    $btCon = New-Object System.Windows.Forms.Button; $btCon.Text = 'Conectar'; $btCon.SetBounds(24, 262, 472, 48)
    $btCon.FlatStyle = 'Flat'; $btCon.BackColor = $azul; $btCon.ForeColor = 'White'; $btCon.FlatAppearance.BorderSize = 0
    $btCon.Font = New-Object Drawing.Font('Segoe UI Semibold', 12); $btCon.Cursor = 'Hand'

    $st = New-Object System.Windows.Forms.Label; $st.SetBounds(24, 326, 472, 96); $st.ForeColor = [Drawing.Color]::FromArgb(60, 60, 60)
    $f.Controls.AddRange(@($topo, $lh, $cbHost, $btAtu, $dica, $lr, $cbRes, $lf, $cbFps, $btCon, $st))
    $f.AcceptButton = $btCon

    $Script:UI = @{ Form = $f; Host = $cbHost; Res = $cbRes; Fps = $cbFps; Conectar = $btCon; Atualizar = $btAtu; Status = $st; Azul = $azul }

    $hist = Get-Historico
    $cbRes.SelectedItem = $hist.Resolucao; if ($cbRes.SelectedIndex -lt 0) { $cbRes.SelectedIndex = 0 }
    $cbFps.SelectedItem = $hist.Fps;       if ($cbFps.SelectedIndex -lt 0) { $cbFps.SelectedIndex = 0 }
    $cbHost.Text = $hist.Ultimo

    $btAtu.Add_Click({ try { Update-Peers } catch { Set-StatusUI ('Erro ao atualizar: ' + $_.Exception.Message) 'erro' } })
    $btCon.Add_Click({ Invoke-Conectar })
    $f.Add_Shown({ try { Update-Peers } catch { } })
    return $f
}

function Set-StatusUI {
    param([string]$Texto, [string]$Tipo = 'info')
    $cor = switch ($Tipo) { 'erro' { [Drawing.Color]::FromArgb(190, 30, 45) } 'ok' { [Drawing.Color]::FromArgb(20, 130, 60) } default { [Drawing.Color]::FromArgb(60, 60, 60) } }
    $Script:UI.Status.ForeColor = $cor
    $Script:UI.Status.Text = $Texto
    [System.Windows.Forms.Application]::DoEvents()
}

function Update-Peers {
    $cb = $Script:UI.Host
    $textoAtual = $cb.Text
    $ts = Get-TailscaleStatus
    $Script:Mapa = @{}
    $cb.Items.Clear()
    foreach ($p in $ts.Peers) { $Script:Mapa[$p.Texto] = $p.Valor; [void]$cb.Items.Add($p.Texto) }
    foreach ($h in (Get-Historico).Hosts) {
        if (-not ($ts.Peers | Where-Object { $_.Valor -eq $h -or $_.HostName -eq $h })) { [void]$cb.Items.Add($h) }
    }
    $cb.Text = $textoAtual
    switch ($ts.Estado) {
        'Running'      { if ($ts.Peers.Count -eq 0) { Set-StatusUI 'Tailscale conectado, mas nenhum outro PC apareceu ainda. Instale o pacote no outro PC (mesma conta) ou digite o IP.' } else { Set-StatusUI ('{0} PC(s) na sua rede Tailscale.' -f $ts.Peers.Count) } }
        'NeedsLogin'   { Set-StatusUI 'O Tailscale está desconectado (precisa fazer login). Abra o ícone do Tailscale e entre na sua conta.' 'erro' }
        'NaoInstalado' { Set-StatusUI 'O Tailscale não está instalado neste PC. Rode o Instalar.bat do pacote.' 'erro' }
        'Stopped'      { Set-StatusUI 'O Tailscale está pausado. Abra o ícone do Tailscale e clique em Conectar.' 'erro' }
        default        { Set-StatusUI 'Não consegui ler o estado do Tailscale. Ele está aberto e conectado?' 'erro' }
    }
}

function Invoke-Conectar {
    $ui = $Script:UI
    $ui.Conectar.Enabled = $false
    try {
        $texto = $ui.Host.Text.Trim()
        if (-not $texto) { Set-StatusUI 'Digite o nome ou o IP do PC de destino.' 'erro'; return }
        $alvo = if ($Script:Mapa.ContainsKey($texto)) { $Script:Mapa[$texto] } else { $texto }
        $res = [string]$ui.Res.SelectedItem; $fps = [string]$ui.Fps.SelectedItem

        $moon = Find-Moonlight
        if (-not $moon) { Set-StatusUI 'O Moonlight não está instalado neste PC. Rode o Instalar.bat do pacote.' 'erro'; return }

        if (Test-AlvoTailscale $alvo) {
            $ts = Get-TailscaleStatus
            if ($ts.Estado -ne 'Running') { Set-StatusUI 'O Tailscale está desconectado. Abra o ícone do Tailscale, entre na sua conta e tente de novo.' 'erro'; return }
        }

        Set-StatusUI "Procurando $alvo ..."
        if (-not (Test-HostAlcancavel -HostAlvo $alvo -Porta $Script:PortaHttp)) {
            Set-StatusUI "Não consegui falar com $alvo. O outro PC pode estar desligado/offline, sem o Sunshine rodando, ou o nome/IP está errado." 'erro'; return
        }

        Set-StatusUI 'Verificando o pareamento...'
        if (-not (Test-MoonlightPareado -Exe $moon -HostAlvo $alvo)) {
            $r = Invoke-Pareamento -Exe $moon -HostAlvo $alvo -Status { param($m) Set-StatusUI $m }
            if ($r.Ok -and -not (Test-MoonlightPareado -Exe $moon -HostAlvo $alvo)) {
                $r = [pscustomobject]@{ Ok = $false; Erro = 'O Moonlight não reconheceu o pareamento depois de concluir.' }
                Write-LogConectar ('FALHA: ' + $r.Erro)
            }
            if (-not $r.Ok) {
                if (-not $r.Erro) { Set-StatusUI 'Conexão cancelada.' 'erro'; return }
                Set-StatusUI ("Não foi possível parear: {0}`nDetalhes em {1}" -f $r.Erro, (Get-ArqLogConectar)) 'erro'; return
            }
            Set-StatusUI 'Pareado com sucesso.' 'ok'
        }

        $opc = Get-MoonlightOpcoes -Exe $moon
        $argsMl = Get-MoonlightStreamArgs -HostAlvo $alvo -App 'Desktop' -Resolucao $res -Fps $fps -Opcoes $opc -ResNativa (Get-ResolucaoNativa)
        Save-Historico -HostNovo $texto -Resolucao $res -Fps $fps
        Set-StatusUI 'Conectando... a tela do outro PC vai abrir em instantes.' 'ok'
        Start-Process -FilePath $moon -ArgumentList $argsMl | Out-Null
    } catch {
        Set-StatusUI ('Erro inesperado: ' + $_.Exception.Message) 'erro'
    } finally { $ui.Conectar.Enabled = $true }
}

if ($SomenteFuncoes) { return }

try {
    Add-Type -AssemblyName System.Windows.Forms
    $janela = New-JanelaConectar
    if ($TesteSemJanela) {
        $n = $janela.Controls.Count
        $janela.Dispose()
        Write-Output ("OK: formulário montado ({0} controles) e descartado." -f $n)
        return
    }
    [void]$janela.ShowDialog()
} catch {
    try { Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.MessageBox]::Show("Erro ao abrir o Conectar:`n" + $_.Exception.Message, 'Conectar a outro PC', 'OK', 'Error') } catch { }
    exit 1
}
