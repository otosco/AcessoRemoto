#requires -Version 5.1
<#
  Conectar a outro PC - escolhe o PC, digita a senha de acesso (uma vez) e conecta (Moonlight -> Sunshine).
  Mostra tambem os dados deste PC (nome/IP Tailscale), troca de senha de acesso e aviso de versao nova.
  Parametros:
    -Idioma pt|en|es     forca o idioma (padrao: o do Windows; tambem ACESSOREMOTO_LANG)
    -Demo [parear]       monta a janela (ou, com "parear", o dialogo Parear celular) com dados ficticios, sem tocar na rede
    -Captura <arquivo>   com -Demo: grava a janela num PNG e sai
    -TesteSemJanela      monta o formulario e descarta (teste)
    -SomenteFuncoes      so carrega as funcoes (teste)
#>
param(
    [string]$Idioma = '',
    [switch]$Demo,
    [Parameter(Position = 0)][string]$Tela = '',
    [string]$Captura = '',
    [switch]$TesteSemJanela,
    [switch]$SomenteFuncoes
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

. (Join-Path $PSScriptRoot 'idioma.ps1')
. (Join-Path $PSScriptRoot 'comum.ps1')
Set-Idioma $Idioma

$Script:DirApp       = $PSScriptRoot
$Script:PastaDados   = Join-Path $env:APPDATA 'AcessoRemoto'
$Script:ArqHistorico = Join-Path $Script:PastaDados 'historico.json'
$Script:ArqSenhas    = Join-Path $Script:PastaDados 'senhas.dat'
$Script:Versao       = Get-VersaoApp
$Script:PortaPainel  = 47990
$Script:PortaHttp    = 47989
$Script:OpcoesRes    = @((T 'c.res_nativa'), '1920x1080', '2560x1440')
$Script:OpcoesFps    = @('60', '120')
$Script:Mapa         = @{}   # texto exibido -> valor (IP) a usar
$Script:ModoDemo     = [bool]$Demo
$Script:TextoEstePc  = ''    # "nome (IP)" para o botao Copiar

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

# Converte o JSON de "tailscale status --json" em objeto simples.
# Estado: Running | NeedsLogin | Stopped | ... | Indisponivel (JSON ilegível)
# NomeEsteMicro/IpEsteMicro = "Self" (este PC).
function ConvertFrom-TailscaleStatus {
    param([string]$Json)
    $vazio = [pscustomobject]@{ Estado = 'Indisponivel'; Peers = @(); NomeEsteMicro = $null; IpEsteMicro = $null }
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
                Texto = ('{0}  —  {1}  —  {2}' -f $nome, $(if ($ip) { $ip } else { $dns }), $(if ($on) { T 'c.online' } else { T 'c.offline' }))
            }
        }
    }
    $peers = @($peers | Sort-Object @{ Expression = { -not $_.Online } }, HostName)
    $self = Get-SelfTailscale $o
    return [pscustomobject]@{ Estado = [string]$o.BackendState; Peers = $peers; NomeEsteMicro = $self.Nome; IpEsteMicro = $self.IP }
}

function Get-TailscaleStatus {
    $exe = Get-TailscaleExe
    if (-not $exe) { return [pscustomobject]@{ Estado = 'NaoInstalado'; Peers = @(); NomeEsteMicro = $null; IpEsteMicro = $null } }
    $r = Invoke-Capturar -Exe $exe -Argumentos 'status --json' -TimeoutSeg 15
    if ($r.Expirou -or [string]::IsNullOrWhiteSpace($r.Saida) -or $r.Saida.TrimStart()[0] -ne '{') {
        return [pscustomobject]@{ Estado = 'Parado'; Peers = @(); NomeEsteMicro = $null; IpEsteMicro = $null }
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

# Diagnostico de um alvo que nao respondeu na porta, a partir do JSON de "tailscale status --json".
# Estado: 'offline' (nao esta no Tailscale ou Online=false) | 'online' (Online=true; o Sunshine e que nao respondeu)
#       | 'generico' (alvo que nao e do Tailscale ou JSON ilegivel). Nome = nome do PC para a mensagem.
function Get-DiagnosticoHost {
    param([string]$HostAlvo, [string]$Json)
    $r = [pscustomobject]@{ Estado = 'generico'; Nome = $HostAlvo }
    $HostAlvo = $HostAlvo.Trim().TrimEnd('.')
    if (-not (Test-AlvoTailscale $HostAlvo)) { return $r }
    if ([string]::IsNullOrWhiteSpace($Json)) { return $r }
    try { $o = $Json | ConvertFrom-Json } catch { return $r }
    if (-not $o -or -not $o.BackendState) { return $r }
    $alvo = $HostAlvo.Trim().TrimEnd('.').ToLowerInvariant()
    $casa = {
        param($n)
        if (-not $n) { return $false }
        if (@($n.TailscaleIPs) -contains $alvo) { return $true }
        if ($n.HostName -and ([string]$n.HostName).ToLowerInvariant() -eq $alvo) { return $true }
        $dns = ([string]$n.DNSName).TrimEnd('.').ToLowerInvariant()
        if ($dns -and ($dns -eq $alvo -or ($dns -split '\.')[0] -eq $alvo)) { return $true }
        return $false
    }
    if (& $casa $o.Self) { $r.Estado = 'online'; return $r }   # o proprio PC
    $achou = $null
    if ($o.Peer) {
        foreach ($prop in $o.Peer.PSObject.Properties) { if (& $casa $prop.Value) { $achou = $prop.Value; break } }
    }
    if (-not $achou) { $r.Estado = 'offline'; return $r }
    if ($achou.HostName) { $r.Nome = [string]$achou.HostName }
    $r.Estado = $(if ($achou.Online -eq $true) { 'online' } else { 'offline' })
    return $r
}

# Mensagem para o usuario conforme o diagnostico (texto no idioma atual).
function Get-MensagemSemResposta {
    param($Diagnostico, [string]$HostAlvo)
    switch ($Diagnostico.Estado) {
        'offline' { return (T 'c.diag_offline' $Diagnostico.Nome) }
        'online'  { return (T 'c.diag_online' $Diagnostico.Nome) }
        default   { return (T 'c.sem_resposta' $HostAlvo) }
    }
}

function Get-TailscaleJsonBruto {
    $exe = Get-TailscaleExe
    if (-not $exe) { return '' }
    $r = Invoke-Capturar -Exe $exe -Argumentos 'status --json' -TimeoutSeg 15
    if ($r.Expirou) { return '' }
    return [string]$r.Saida
}

function Test-MoonlightPareado {
    param([string]$Exe, [string]$HostAlvo, [int]$TimeoutSeg = 25)
    $r = Invoke-Capturar -Exe $Exe -Argumentos ('list "{0}"' -f $HostAlvo) -TimeoutSeg $TimeoutSeg
    if ($r.Expirou) { return $false }
    if ($r.Codigo -ne 0) { return $false }
    if ($r.Saida -match '(?i)not paired|n[aã]o pareado|pair') { if ($r.Saida -match '(?i)not paired|n[aã]o pareado') { return $false } }
    return $true
}

# ------------------------------------------------------------ painel Sunshine (PIN)
function Write-LogConectar {
    # Log de diagnóstico do pareamento: %LOCALAPPDATA%\AcessoRemoto\conectar.log (nunca grava senha).
    param([string]$Texto)
    if ($Script:ModoDemo) { return }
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
        if ($resp.status -eq $true) { return [pscustomobject]@{ Ok = $true; Erro = ''; Senha = $false; Recusado = $false } }
        return [pscustomobject]@{ Ok = $false; Erro = (T 'c.p_recusou_pin'); Senha = $false; Recusado = $true }
    } catch {
        $cod = 0; try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
        Write-LogConectar ("erro no POST /api/pin (HTTP {0}): {1} {2}" -f $cod, $_.Exception.Message, $_.ErrorDetails.Message)
        return [pscustomobject]@{ Ok = $false; Erro = $_.Exception.Message; Senha = ($cod -eq 401); Recusado = $false }
    }
}

# ------------------------------------------------------------ diálogos
function Show-Credenciais {
    # Retorna @{Usuario;Senha;Lembrar} ou $null (cancelou). Usuario padrão: acesso.
    param([string]$HostAlvo, [string]$Aviso = '')
    $f = New-Object System.Windows.Forms.Form
    $f.Text = (T 'c.cred_titulo' $HostAlvo)
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(420, 220); $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.TopMost = $true
    $l = New-Object System.Windows.Forms.Label
    $l.Text = (T 'c.cred_intro' $HostAlvo)
    $l.SetBounds(16, 12, 388, 44)
    $la = New-Object System.Windows.Forms.Label; $la.ForeColor = [Drawing.Color]::FromArgb(190, 30, 45); $la.Text = $Aviso; $la.SetBounds(16, 58, 388, 22)
    $lu = New-Object System.Windows.Forms.Label; $lu.Text = (T 'c.cred_usuario'); $lu.SetBounds(16, 90, 100, 22); $lu.Visible = $false
    $tu = New-Object System.Windows.Forms.TextBox; $tu.SetBounds(120, 87, 284, 26); $tu.Text = 'acesso'; $tu.Visible = $false
    $ls = New-Object System.Windows.Forms.Label; $ls.Text = (T 'c.cred_senha'); $ls.SetBounds(16, 90, 100, 22)
    $ts = New-Object System.Windows.Forms.TextBox; $ts.SetBounds(120, 87, 284, 26); $ts.UseSystemPasswordChar = $true
    $lem = New-Object System.Windows.Forms.CheckBox; $lem.Text = (T 'c.cred_lembrar'); $lem.Checked = $true; $lem.SetBounds(120, 120, 284, 24)
    $lk = New-Object System.Windows.Forms.LinkLabel; $lk.Text = (T 'c.cred_outro_usuario'); $lk.Font = New-Object Drawing.Font('Segoe UI', 8.5); $lk.SetBounds(16, 176, 150, 20)
    $ok = New-Object System.Windows.Forms.Button; $ok.Text = (T 'c.cred_botao'); $ok.SetBounds(228, 168, 84, 32); $ok.DialogResult = 'OK'
    $ca = New-Object System.Windows.Forms.Button; $ca.Text = (T 'g.cancelar'); $ca.SetBounds(320, 168, 84, 32); $ca.DialogResult = 'Cancel'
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
    return [pscustomobject]@{ Proc = $p; Out = $o; Err = $e; Inicio = (Get-Date) }
}

function Get-SaidaPar {
    param($Par, [int]$Max = 12)
    try { return ((@(Get-Content -LiteralPath $Par.Out -ErrorAction SilentlyContinue) + @(Get-Content -LiteralPath $Par.Err -ErrorAction SilentlyContinue)) | Where-Object { $_ } | Select-Object -Last $Max) -join ' || ' } catch { return '' }
}

function Stop-ParMoonlight {
    param($Par)
    if (-not $Par) { return }
    try { if (-not $Par.Proc.HasExited) { $Par.Proc.Kill() } } catch { }
    Remove-Item $Par.Out, $Par.Err -Force -ErrorAction SilentlyContinue
}

# Texto de tudo o que o "pair" disse: a saida redirecionada + o log que o Moonlight grava em %TEMP%\Moonlight-<epoch>.log
# (sem console ele escreve la, e e la que aparece "Found unexpected PC"). Desde = hora em que o pair comecou.
function Get-SaidaParCompleta {
    param($Par, [datetime]$Desde = [datetime]::MinValue, [string]$PastaTemp = $env:TEMP)
    $txt = ''
    try { $txt = (@(Get-Content -LiteralPath $Par.Out -ErrorAction SilentlyContinue) + @(Get-Content -LiteralPath $Par.Err -ErrorAction SilentlyContinue)) -join "`n" } catch { }
    try {
        $log = Get-ChildItem -LiteralPath $PastaTemp -Filter 'Moonlight-*.log' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -ge $Desde.AddSeconds(-5) } | Sort-Object LastWriteTime | Select-Object -Last 1
        if ($log) {
            $fs = New-Object IO.FileStream($log.FullName, 'Open', 'Read', 'ReadWrite, Delete')
            try { $sr = New-Object IO.StreamReader($fs); $txt += "`n" + $sr.ReadToEnd() } finally { $fs.Dispose() }
        }
    } catch { }
    return $txt
}

# Decide o que fazer enquanto o pedido de pareamento NAO apareceu no Sunshine (funcao pura).
#   'esperar'      segue esperando o pedido
#   'limpar-host'  o Moonlight guarda este host com identidade velha: apagar a entrada dele e refazer (so uma vez)
#   'falhar'       acabou o tempo
# Pedidos = quantos pedidos utilizaveis ja apareceram; Segundos = tempo desde que o pair iniciou.
function Get-AcaoParSemPedido {
    param([string]$Saida, [int]$Pedidos, [double]$Segundos, [bool]$ParVivo = $true, [bool]$JaLimpou = $false, [double]$LimiteSeg = 30)
    if ($Pedidos -gt 0) { return 'esperar' }
    if (-not $JaLimpou) {
        if ($Saida -match 'Found unexpected PC' -and $Segundos -ge 8) { return 'limpar-host' }
        if ($ParVivo -and $Segundos -ge 20) { return 'limpar-host' }
    }
    if ($Segundos -ge $LimiteSeg) { return 'falhar' }
    return 'esperar'
}

# ---- registro do Moonlight (Qt QSettings em HKCU) ----
# Formato observado (Moonlight 6.x): ...\Moonlight\hosts  (size = QWORD, quantidade) e subchaves 1..N, cada uma com os
# valores hostname, uuid, srvcert, localaddress/localport, remoteaddress, ipv6address, manualaddress/manualport e a
# subchave apps\. O par do cliente (certificate/key/uniqueid) fica na raiz e NAO e tocado aqui.
$Script:ChaveMoonlight = 'HKCU:\Software\Moonlight Game Streaming Project\Moonlight'

function Stop-MoonlightProcessos {
    try { Get-Process -Name 'Moonlight' -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill(); [void]$_.WaitForExit(3000) } catch { } } } catch { }
}

# Remove do array "hosts" so as entradas do host alvo (por endereco ou nome) e recompacta os indices 1..N.
# Falhando no meio, apaga o array inteiro (o Moonlight redescobre). Retorna @{Removidos; Modo(entrada|tudo|nada); Erro}.
function Remove-HostMoonlightRegistro {
    param([string]$HostAlvo, [string]$Chave = $Script:ChaveMoonlight)
    $res = [pscustomobject]@{ Removidos = 0; Modo = 'nada'; Erro = '' }
    $hk = $Chave.TrimEnd('\') + '\hosts'
    if (-not (Test-Path -LiteralPath $hk)) { return $res }
    $alvo = $HostAlvo.Trim().TrimEnd('.').ToLowerInvariant()
    $curto = ($alvo -split '\.')[0]
    $paraReg = { param($c) ($c -replace '^HKCU:', 'HKCU' -replace '^HKEY_CURRENT_USER:', 'HKCU').TrimEnd('\') }
    try {
        $entradas = @(Get-ChildItem -LiteralPath $hk | Where-Object { $_.PSChildName -match '^\d+$' } | Sort-Object { [int]$_.PSChildName })
        $ficam = New-Object Collections.ArrayList
        $apagar = @()
        foreach ($e in $entradas) {
            $p = Get-ItemProperty -LiteralPath $e.PSPath
            $casa = $false
            foreach ($campo in 'manualaddress', 'localaddress', 'remoteaddress', 'ipv6address') {
                $v = [string]$p.$campo
                if ($v -and $v.Trim().TrimEnd('.').ToLowerInvariant() -eq $alvo) { $casa = $true }
            }
            $nome = ([string]$p.hostname).Trim().ToLowerInvariant()
            if ($nome -and ($nome -eq $alvo -or ($alvo -notmatch '^[\d.:]+$' -and $nome -eq $curto))) { $casa = $true }
            if ($casa) { $apagar += $e } else { [void]$ficam.Add($e) }
        }
        if ($apagar.Count -eq 0) { return $res }
        foreach ($e in $apagar) { Remove-Item -LiteralPath $e.PSPath -Recurse -Force }
        $novo = 0
        foreach ($e in $ficam) {
            $novo++
            $velho = [int]$e.PSChildName
            if ($velho -ne $novo) {
                $src = & $paraReg $e.PSPath.Replace('Microsoft.PowerShell.Core\Registry::HKEY_CURRENT_USER', 'HKCU')
                $dst = (& $paraReg $hk) + '\' + $novo
                $null = & reg.exe copy $src $dst /s /f
                if ($LASTEXITCODE -ne 0) { throw "reg copy falhou ($LASTEXITCODE)" }
                Remove-Item -LiteralPath $e.PSPath -Recurse -Force
            }
        }
        Set-ItemProperty -LiteralPath $hk -Name 'size' -Value ([int64]$ficam.Count) -Type QWord
        $res.Removidos = $apagar.Count; $res.Modo = 'entrada'
    } catch {
        $res.Erro = $_.Exception.Message
        try {
            Remove-Item -LiteralPath $hk -Recurse -Force
            New-Item -Path $hk -Force | Out-Null
            Set-ItemProperty -LiteralPath $hk -Name 'size' -Value ([int64]0) -Type QWord
            $res.Modo = 'tudo'
        } catch { $res.Erro += ' / ' + $_.Exception.Message }
    }
    return $res
}

# Mata o pair, fecha o Moonlight e tira so este host do registro dele.
function Invoke-LimpezaHostMoonlight {
    param($Par, [string]$HostAlvo)
    Write-LogConectar ("host com identidade velha no Moonlight: limpando a entrada de {0}" -f $HostAlvo)
    if ($Par) { try { if (-not $Par.Proc.HasExited) { $Par.Proc.Kill() } } catch { } }
    Stop-MoonlightProcessos
    Wait-ComDoEvents 500
    $r = Remove-HostMoonlightRegistro -HostAlvo $HostAlvo
    Write-LogConectar ("limpeza do registro do Moonlight: modo={0} removidos={1} {2}" -f $r.Modo, $r.Removidos, $r.Erro)
    return $r
}

# Espera a confirmacao do pareamento: o processo pair sair com codigo 0 OU "moonlight list" mostrar o host pareado
# (o Moonlight as vezes pareia e deixa o processo pendurado). Checa o list a cada IntervaloListaSeg.
# Retorna @{Ok; Via(processo|list|''); Codigo}. TestePareado e injetavel nos testes.
function Wait-ConfirmacaoPareamento {
    param($Par, [scriptblock]$TestePareado, [int]$TimeoutSeg = 30, [double]$IntervaloListaSeg = 3, [scriptblock]$Cancelado = { $false })
    $r = [pscustomobject]@{ Ok = $false; Via = ''; Codigo = $null }
    $fim = (Get-Date).AddSeconds($TimeoutSeg)
    $proxList = (Get-Date).AddSeconds($IntervaloListaSeg)
    while ((Get-Date) -lt $fim) {
        if ($Par.Proc.HasExited) {
            $r.Codigo = $Par.Proc.ExitCode
            if ($r.Codigo -eq 0) { $r.Ok = $true; $r.Via = 'processo'; return $r }
            if (& $TestePareado) { $r.Ok = $true; $r.Via = 'list'; return $r }
            return $r
        }
        if ((Get-Date) -ge $proxList) {
            if (& $TestePareado) {
                $r.Ok = $true; $r.Via = 'list'
                try { if (-not $Par.Proc.HasExited) { $Par.Proc.Kill() } } catch { }
                return $r
            }
            $proxList = (Get-Date).AddSeconds($IntervaloListaSeg)
        }
        Start-Sleep -Milliseconds 200
        try { [System.Windows.Forms.Application]::DoEvents() } catch { }
        if (& $Cancelado) { break }
    }
    return $r
}

# Entre os pedidos pendentes, o MAIS RECENTE (o ultimo da lista) do mesmo endereco; sem endereco, cai na escolha normal.
function Select-PedidoMaisRecente {
    param($Pedidos, [string]$Endereco, [string[]]$MeusIps)
    $lista = @($Pedidos | Where-Object { $_ })
    if ($lista.Count -eq 0) { return $null }
    if ($Endereco) {
        $end = ConvertTo-IpSimples $Endereco
        $m = $lista | Where-Object { (ConvertTo-IpSimples ([string]$_.address)) -eq $end } | Select-Object -Last 1
        if ($m) { return $m }
    }
    return (Select-PedidoPendente -Pedidos $lista -MeusIps $MeusIps)
}

# Envia o PIN; se o Sunshine responder status:false, repete UMA vez com o pedido mais recente do mesmo endereco.
# Enviar = { param($idPedido) -> resultado de Send-PinSunshine }; ObterPedidos = { -> resultado de Get-PedidosPin }.
function Invoke-EnvioPinComRetry {
    param($Alvo, [scriptblock]$Enviar, [scriptblock]$ObterPedidos, [string[]]$MeusIps)
    $id = if ($Alvo) { [string]$Alvo.id } else { '' }
    $r = & $Enviar $id
    if ($r.Ok -or $r.Senha -or -not $r.Recusado) { return $r }
    Write-LogConectar 'POST recusado (status false): buscando o pedido mais recente e repetindo uma vez'
    Wait-ComDoEvents 1000
    $g = & $ObterPedidos
    if ($g.Estado -eq 'ok') {
        $novo = Select-PedidoMaisRecente -Pedidos $g.Pedidos -Endereco $(if ($Alvo) { [string]$Alvo.address } else { '' }) -MeusIps $MeusIps
        if ($novo) { return (& $Enviar ([string]$novo.id)) }
    } elseif ($g.Estado -eq 'semlista') { return (& $Enviar '') }
    return $r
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
        & $Status (T 'c.p_verificando_senha')
        $g = Get-PedidosPin -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha
        Write-LogConectar ("verificacao da senha: usuario={0} estado={1} {2}" -f $cred.Usuario, $g.Estado, $g.Detalhe)
        if ($g.Estado -eq 'senha') {
            if ($lembrada) { Remove-SenhaLembrada -HostAlvo $HostAlvo; Write-LogConectar 'senha lembrada apagada (401)' }
            $aviso = (T 'c.p_senha_incorreta_tente'); $cred = $null; continue
        }
        break
    }
    if (-not $cred) { return (& $falha (T 'c.p_senha_incorreta')) }
    if ($g.Estado -eq 'erro') { return (& $falha (T 'c.p_sem_painel' $HostAlvo $Script:PortaPainel $g.Detalhe)) }

    # 2) inicia o pair e espera o pedido aparecer no host
    $par = $null
    try {
        & $Status (T 'c.p_pedindo')
        $par = Start-ParMoonlight -Exe $Exe -HostAlvo $HostAlvo -Pin $pin
        $reinicios = 0; $alvo = $null; $semLista = ($g.Estado -eq 'semlista'); $n = 0; $limpou = $false
        $meus = Get-MeusIps
        Write-LogConectar ("meus IPs: " + ($meus -join ','))
        while (-not $alvo -and -not $semLista) {
            $seg = ((Get-Date) - $par.Inicio).TotalSeconds
            if ($par.Proc.HasExited) {
                $cod = $par.Proc.ExitCode
                $saidaPar = Get-SaidaParCompleta -Par $par -Desde $par.Inicio
                Write-LogConectar ("pair saiu antes do PIN (codigo {0}): {1}" -f $cod, (Get-SaidaPar $par))
                if (-not $limpou -and $saidaPar -match 'Found unexpected PC') {
                    $limpou = $true
                    Stop-ParMoonlight $par
                    [void](Invoke-LimpezaHostMoonlight -Par $null -HostAlvo $HostAlvo)
                    $par = Start-ParMoonlight -Exe $Exe -HostAlvo $HostAlvo -Pin $pin
                    continue
                }
                if ($reinicios -ge 1) { return (& $falha (T 'c.p_encerrou' $cod)) }
                $reinicios++
                Stop-ParMoonlight $par
                $par = Start-ParMoonlight -Exe $Exe -HostAlvo $HostAlvo -Pin $pin
                continue
            }
            $n++
            $g = Get-PedidosPin -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha
            Write-LogConectar ("polling {0}: estado={1} pedidos={2} enderecos=[{3}] {4}" -f $n, $g.Estado, @($g.Pedidos).Count, ((@($g.Pedidos) | ForEach-Object { $_.address }) -join ','), $g.Detalhe)
            if ($g.Estado -eq 'senha') { Remove-SenhaLembrada -HostAlvo $HostAlvo; return (& $falha (T 'c.p_senha_incorreta')) }
            if ($g.Estado -eq 'semlista') { $semLista = $true; break }
            if ($g.Estado -eq 'ok') { $alvo = Select-PedidoPendente -Pedidos $g.Pedidos -MeusIps $meus; if ($alvo) { break } }
            $acao = Get-AcaoParSemPedido -Saida (Get-SaidaParCompleta -Par $par -Desde $par.Inicio) -Pedidos 0 -Segundos $seg -ParVivo (-not $par.Proc.HasExited) -JaLimpou $limpou
            if ($acao -eq 'limpar-host') {
                $limpou = $true
                Write-LogConectar ("sem pedido ha {0:N0}s: {1}" -f $seg, (Get-SaidaPar $par))
                Stop-ParMoonlight $par
                [void](Invoke-LimpezaHostMoonlight -Par $null -HostAlvo $HostAlvo)
                $par = Start-ParMoonlight -Exe $Exe -HostAlvo $HostAlvo -Pin $pin
                continue
            }
            if ($acao -eq 'falhar') { return (& $falha (T 'c.p_pedido_nao_apareceu')) }
            Wait-ComDoEvents 1000
        }
        if ($semLista) { Write-LogConectar 'host sem lista de pedidos (Sunshine antigo): POST sem pairing_id'; Wait-ComDoEvents 2000 }

        # 3) envia o PIN
        & $Status (T 'c.p_enviando')
        $r = Invoke-EnvioPinComRetry -Alvo $alvo -MeusIps $meus `
            -Enviar { param($id) Send-PinSunshine -HostAlvo $HostAlvo -Pin $pin -Usuario $cred.Usuario -Senha $cred.Senha -NomeMicro $env:COMPUTERNAME -PairingId $id } `
            -ObterPedidos { Get-PedidosPin -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha }
        if (-not $r.Ok) {
            if ($r.Senha) { Remove-SenhaLembrada -HostAlvo $HostAlvo; return (& $falha (T 'c.p_senha_incorreta')) }
            return (& $falha $r.Erro)
        }
        if ($cred.Lembrar -and -not $lembrada) { [void](Save-SenhaLembrada -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha) }

        # 4) espera o Moonlight confirmar: o pair sair com codigo 0 OU o "list" mostrar o host pareado
        & $Status (T 'c.p_finalizando')
        $conf = Wait-ConfirmacaoPareamento -Par $par -TestePareado { Test-MoonlightPareado -Exe $Exe -HostAlvo $HostAlvo -TimeoutSeg 8 } -TimeoutSeg 30 -IntervaloListaSeg 3
        Write-LogConectar ("confirmacao do pareamento: ok={0} via={1} codigo={2}; saida: {3}" -f $conf.Ok, $conf.Via, $conf.Codigo, (Get-SaidaPar $par))
        if ($conf.Ok) { return [pscustomobject]@{ Ok = $true; Erro = '' } }
        if ($null -ne $conf.Codigo) { return (& $falha (T 'c.p_nao_parear' $conf.Codigo)) }
        return (& $falha (T 'c.p_nao_confirmou'))
    } finally { Stop-ParMoonlight $par }
}

# ------------------------------------------------------------ QR code (so para mostrar o IP)
# Codificador minimo: modo byte, versoes 1 a 3 (ate 42 bytes), correcao de erro M, mascara pela penalidade.
function Enable-QrCodigo {
    if ('AcessoRemotoQr' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Text;
public class AcessoRemotoQr {
    static readonly int[] DadosCw = { 0, 16, 28, 44 };   // codewords de dados (nivel M, 1 bloco)
    static readonly int[] EccCw   = { 0, 10, 16, 26 };   // codewords de correcao

    static int Mul(int x, int y) {
        int z = 0;
        for (int i = 7; i >= 0; i--) { z = (z << 1) ^ ((z >> 7) * 0x11D); z ^= ((y >> i) & 1) * x; }
        return z;
    }
    static byte[] Ecc(byte[] dados, int grau) {
        byte[] g = new byte[grau]; g[grau - 1] = 1;
        int raiz = 1;
        for (int i = 0; i < grau; i++) {
            for (int j = 0; j < grau; j++) { g[j] = (byte)Mul(g[j], raiz); if (j + 1 < grau) g[j] ^= g[j + 1]; }
            raiz = Mul(raiz, 2);
        }
        byte[] r = new byte[grau];
        foreach (byte b in dados) {
            int f = b ^ r[0];
            Array.Copy(r, 1, r, 0, grau - 1); r[grau - 1] = 0;
            for (int i = 0; i < grau; i++) r[i] ^= (byte)Mul(g[i], f);
        }
        return r;
    }
    static void Anexar(byte[] d, ref int nb, int val, int len) {
        for (int i = len - 1; i >= 0; i--) {
            if (((val >> i) & 1) != 0) d[nb >> 3] |= (byte)(0x80 >> (nb & 7));
            nb++;
        }
    }

    int tam; bool[,] m; bool[,] fn;
    void Set(int x, int y, bool v) { m[y, x] = v; fn[y, x] = true; }

    void FormatoBits(int mascara) {
        int dados = mascara;   // nivel M = 00
        int rem = dados;
        for (int i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >> 9) * 0x537);
        int bits = ((dados << 10) | rem) ^ 0x5412;
        for (int i = 0; i <= 5; i++) Set(8, i, ((bits >> i) & 1) != 0);
        Set(8, 7, ((bits >> 6) & 1) != 0); Set(8, 8, ((bits >> 7) & 1) != 0); Set(7, 8, ((bits >> 8) & 1) != 0);
        for (int i = 9; i < 15; i++) Set(14 - i, 8, ((bits >> i) & 1) != 0);
        for (int i = 0; i < 8; i++) Set(tam - 1 - i, 8, ((bits >> i) & 1) != 0);
        for (int i = 8; i < 15; i++) Set(8, tam - 15 + i, ((bits >> i) & 1) != 0);
        Set(8, tam - 8, true);
    }
    void Finder(int cx, int cy) {
        for (int dy = -4; dy <= 4; dy++) for (int dx = -4; dx <= 4; dx++) {
            int d = Math.Max(Math.Abs(dx), Math.Abs(dy)); int x = cx + dx, y = cy + dy;
            if (x >= 0 && x < tam && y >= 0 && y < tam) Set(x, y, d != 2 && d != 4);
        }
    }
    void Funcoes(int v) {
        for (int i = 0; i < tam; i++) { Set(6, i, i % 2 == 0); Set(i, 6, i % 2 == 0); }
        Finder(3, 3); Finder(tam - 4, 3); Finder(3, tam - 4);
        if (v >= 2) {
            int c = tam - 7;
            for (int dy = -2; dy <= 2; dy++) for (int dx = -2; dx <= 2; dx++)
                Set(c + dx, c + dy, Math.Max(Math.Abs(dx), Math.Abs(dy)) != 1);
        }
        FormatoBits(0);
    }
    void Posicionar(byte[] cw) {
        int i = 0;
        for (int dir = tam - 1; dir >= 1; dir -= 2) {
            if (dir == 6) dir = 5;
            for (int vert = 0; vert < tam; vert++) for (int j = 0; j < 2; j++) {
                int x = dir - j; bool sobe = ((dir + 1) & 2) == 0; int y = sobe ? tam - 1 - vert : vert;
                if (!fn[y, x] && i < cw.Length * 8) { m[y, x] = ((cw[i >> 3] >> (7 - (i & 7))) & 1) != 0; i++; }
            }
        }
    }
    void Mascara(int k) {
        for (int y = 0; y < tam; y++) for (int x = 0; x < tam; x++) {
            bool inv;
            switch (k) {
                case 0: inv = (x + y) % 2 == 0; break;
                case 1: inv = y % 2 == 0; break;
                case 2: inv = x % 3 == 0; break;
                case 3: inv = (x + y) % 3 == 0; break;
                case 4: inv = (x / 3 + y / 2) % 2 == 0; break;
                case 5: inv = x * y % 2 + x * y % 3 == 0; break;
                case 6: inv = (x * y % 2 + x * y % 3) % 2 == 0; break;
                default: inv = ((x + y) % 2 + x * y % 3) % 2 == 0; break;
            }
            if (inv && !fn[y, x]) m[y, x] = !m[y, x];
        }
    }
    bool Cel(bool linha, int a, int b) { return linha ? m[a, b] : m[b, a]; }
    int Penalidade() {
        int p = 0;
        for (int t = 0; t < 2; t++) {
            bool linha = (t == 0);
            for (int a = 0; a < tam; a++) {
                int run = 1;
                for (int b = 1; b < tam; b++) {
                    if (Cel(linha, a, b) == Cel(linha, a, b - 1)) { run++; if (run == 5) p += 3; else if (run > 5) p++; }
                    else run = 1;
                }
                for (int b = 0; b + 11 <= tam; b++) {
                    bool ok1 = true, ok2 = true;
                    int[] p1 = { 1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0 };
                    int[] p2 = { 0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1 };
                    for (int k = 0; k < 11; k++) {
                        int v = Cel(linha, a, b + k) ? 1 : 0;
                        if (v != p1[k]) ok1 = false;
                        if (v != p2[k]) ok2 = false;
                    }
                    if (ok1) p += 40;
                    if (ok2) p += 40;
                }
            }
        }
        for (int y = 0; y < tam - 1; y++) for (int x = 0; x < tam - 1; x++) {
            bool c = m[y, x];
            if (c == m[y, x + 1] && c == m[y + 1, x] && c == m[y + 1, x + 1]) p += 3;
        }
        int escuros = 0;
        for (int y = 0; y < tam; y++) for (int x = 0; x < tam; x++) if (m[y, x]) escuros++;
        int total = tam * tam;
        int kk = (Math.Abs(escuros * 20 - total * 10) + total - 1) / total - 1;
        p += kk * 10;
        return p;
    }

    public static bool[,] Codificar(string texto) {
        byte[] b = Encoding.UTF8.GetBytes(texto);
        int v = 0;
        for (int i = 1; i <= 3; i++) if (b.Length <= (8 * DadosCw[i] - 12) / 8) { v = i; break; }
        if (v == 0) throw new ArgumentException("Texto longo demais para o QR (maximo 42 bytes).");
        byte[] dados = new byte[DadosCw[v]];
        int nb = 0;
        Anexar(dados, ref nb, 4, 4); Anexar(dados, ref nb, b.Length, 8);
        foreach (byte x in b) Anexar(dados, ref nb, x, 8);
        int cap = 8 * DadosCw[v];
        nb += Math.Min(4, cap - nb);
        nb = (nb + 7) / 8 * 8;
        for (int pad = 0xEC; nb < cap; pad ^= 0xEC ^ 0x11) Anexar(dados, ref nb, pad, 8);
        byte[] ecc = Ecc(dados, EccCw[v]);
        byte[] todos = new byte[dados.Length + ecc.Length];
        Array.Copy(dados, 0, todos, 0, dados.Length); Array.Copy(ecc, 0, todos, dados.Length, ecc.Length);

        AcessoRemotoQr q = new AcessoRemotoQr();
        q.tam = 17 + 4 * v; q.m = new bool[q.tam, q.tam]; q.fn = new bool[q.tam, q.tam];
        q.Funcoes(v);
        q.Posicionar(todos);
        int melhor = -1, melhorPen = int.MaxValue;
        for (int k = 0; k < 8; k++) {
            q.Mascara(k); q.FormatoBits(k);
            int pen = q.Penalidade();
            if (pen < melhorPen) { melhor = k; melhorPen = pen; }
            q.Mascara(k);   // desfaz
        }
        q.Mascara(melhor); q.FormatoBits(melhor);
        return q.m;
    }
}
'@
}

# Bitmap do QR (modulos quadrados, borda branca de 4 modulos), no maior tamanho inteiro que cabe em $Lado.
function New-QrBitmap {
    param([string]$Texto, [int]$Lado = 148)
    Enable-QrCodigo
    $mx = [AcessoRemotoQr]::Codificar($Texto)
    $n = $mx.GetLength(0)
    $esc = [Math]::Max(1, [Math]::Floor($Lado / ($n + 8)))
    $px = ($n + 8) * $esc
    $bmp = New-Object Drawing.Bitmap($px, $px)
    $g = [Drawing.Graphics]::FromImage($bmp)
    try {
        $g.Clear([Drawing.Color]::White)
        for ($y = 0; $y -lt $n; $y++) {
            for ($x = 0; $x -lt $n; $x++) {
                if ($mx[$y, $x]) { $g.FillRectangle([Drawing.Brushes]::Black, (($x + 4) * $esc), (($y + 4) * $esc), $esc, $esc) }
            }
        }
    } finally { $g.Dispose() }
    return $bmp
}

# ------------------------------------------------------------ parear celular / tablet
# Pedidos que NAO vieram deste PC (o celular): descarta o proprio PC (IP local ou loopback).
function Get-CandidatosCelular {
    param($Pedidos, [string[]]$MeusIps)
    $meus = @($MeusIps | Where-Object { $_ } | ForEach-Object { ConvertTo-IpSimples $_ }) + @('127.0.0.1', '::1')
    return @(@($Pedidos) | Where-Object { $_ } | Where-Object { $meus -notcontains (ConvertTo-IpSimples ([string]$_.address)) })
}

# Estado: nenhum | um | varios
function Select-PedidoCelular {
    param($Pedidos, [string[]]$MeusIps)
    $c = @(Get-CandidatosCelular -Pedidos $Pedidos -MeusIps $MeusIps)
    $estado = if ($c.Count -eq 0) { 'nenhum' } elseif ($c.Count -eq 1) { 'um' } else { 'varios' }
    return [pscustomobject]@{ Estado = $estado; Pedido = $(if ($c.Count -eq 1) { $c[0] } else { $null }); Candidatos = $c }
}

function Show-EscolhaCelular {
    # Mostra a lista de pedidos (nome + endereco). Retorna o pedido escolhido ou $null.
    param($Candidatos)
    $f = New-Object System.Windows.Forms.Form
    $f.Text = (T 'c.pc_escolha_titulo')
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(420, 250); $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.TopMost = $true
    $l = New-Object System.Windows.Forms.Label; $l.Text = (T 'c.pc_escolha_intro'); $l.SetBounds(16, 12, 388, 44)
    $lb = New-Object System.Windows.Forms.ListBox; $lb.SetBounds(16, 60, 388, 130)
    foreach ($c in $Candidatos) {
        $nome = if ($c.name) { [string]$c.name } else { T 'c.pc_celular_padrao' }
        [void]$lb.Items.Add((T 'c.pc_escolha_item' $nome (ConvertTo-IpSimples ([string]$c.address))))
    }
    $lb.SelectedIndex = 0
    $ok = New-Object System.Windows.Forms.Button; $ok.Text = (T 'c.pc_btn_parear'); $ok.SetBounds(228, 202, 84, 32); $ok.DialogResult = 'OK'
    $ca = New-Object System.Windows.Forms.Button; $ca.Text = (T 'g.cancelar'); $ca.SetBounds(320, 202, 84, 32); $ca.DialogResult = 'Cancel'
    $f.Controls.AddRange(@($l, $lb, $ok, $ca)); $f.AcceptButton = $ok; $f.CancelButton = $ca
    $d = $f.ShowDialog()
    $idx = $lb.SelectedIndex
    $f.Dispose()
    if ($d -eq 'OK' -and $idx -ge 0) { return @($Candidatos)[$idx] }
    return $null
}

# Pareia um celular/tablet com o Sunshine de $HostAlvo usando o PIN que o celular mostrou.
# Retorna @{Ok; Erro}. Erro vazio = o usuario cancelou.
function Invoke-ParearCelular {
    param([string]$HostAlvo, [string]$Pin, [scriptblock]$Status, [string[]]$HostsSenha = @(),
          [scriptblock]$Escolher = { param($c) @($c)[0] }, [int]$EsperaSeg = 20)
    $falha = { param($m) Write-LogConectar ("FALHA (celular): " + $m); [pscustomobject]@{ Ok = $false; Erro = $m } }
    Write-LogConectar ("=== parear celular em {0} (inicio)" -f $HostAlvo)

    # 1) senha: a lembrada (deste host ou do alias) ou a digitada
    $cred = $null; $lembrada = $false; $chaveLembrada = $HostAlvo
    foreach ($h in (@($HostAlvo) + @($HostsSenha))) {
        if (-not $h) { continue }
        $cred = Get-SenhaLembrada -HostAlvo $h
        if ($cred) { $lembrada = $true; $chaveLembrada = $h; break }
    }
    Write-LogConectar ("senha lembrada: {0}" -f $lembrada)
    $aviso = ''; $g = $null
    for ($t = 0; $t -lt 4; $t++) {
        if (-not $cred) {
            $cred = Show-Credenciais -HostAlvo $HostAlvo -Aviso $aviso
            if ($null -eq $cred) { return [pscustomobject]@{ Ok = $false; Erro = '' } }
            $lembrada = $false
        }
        & $Status (T 'c.p_verificando_senha')
        $g = Get-PedidosPin -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha
        Write-LogConectar ("verificacao da senha: usuario={0} estado={1} {2}" -f $cred.Usuario, $g.Estado, $g.Detalhe)
        if ($g.Estado -eq 'senha') {
            if ($lembrada) { Remove-SenhaLembrada -HostAlvo $chaveLembrada }
            $aviso = (T 'c.p_senha_incorreta_tente'); $cred = $null; continue
        }
        break
    }
    if (-not $cred) { return (& $falha (T 'c.p_senha_incorreta')) }
    if ($g.Estado -eq 'erro') { return (& $falha (T 'c.p_sem_painel' $HostAlvo $Script:PortaPainel $g.Detalhe)) }

    # 2) espera o pedido do celular (ate $EsperaSeg s)
    & $Status (T 'c.pc_aguardando')
    $meus = Get-MeusIps
    $limite = (Get-Date).AddSeconds($EsperaSeg)
    $sel = $null; $n = 0; $semLista = ($g.Estado -eq 'semlista')
    while (-not $semLista) {
        if ($g.Estado -eq 'ok') {
            $sel = Select-PedidoCelular -Pedidos $g.Pedidos -MeusIps $meus
            Write-LogConectar ("polling {0}: pedidos={1} candidatos={2}" -f $n, @($g.Pedidos).Count, @($sel.Candidatos).Count)
            if ($sel.Estado -ne 'nenhum') { break }
        }
        if ((Get-Date) -gt $limite) { return (& $falha (T 'c.pc_nenhum_pedido')) }
        Wait-ComDoEvents 1000
        $n++
        $g = Get-PedidosPin -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha
        if ($g.Estado -eq 'senha') { Remove-SenhaLembrada -HostAlvo $chaveLembrada; return (& $falha (T 'c.p_senha_incorreta')) }
        if ($g.Estado -eq 'semlista') { $semLista = $true }
    }

    # 3) escolhe o pedido e envia o PIN
    $alvo = $null
    if (-not $semLista) {
        $alvo = if ($sel.Estado -eq 'um') { $sel.Pedido } else { & $Escolher $sel.Candidatos }
        if (-not $alvo) { return [pscustomobject]@{ Ok = $false; Erro = '' } }
    }
    $nome = if ($alvo -and $alvo.name) { [string]$alvo.name } else { T 'c.pc_celular_padrao' }
    $idPedido = if ($alvo) { [string]$alvo.id } else { '' }
    & $Status (T 'c.p_enviando')
    $r = Send-PinSunshine -HostAlvo $HostAlvo -Pin $Pin -Usuario $cred.Usuario -Senha $cred.Senha -NomeMicro $nome -PairingId $idPedido
    if (-not $r.Ok) {
        if ($r.Senha) { Remove-SenhaLembrada -HostAlvo $chaveLembrada; return (& $falha (T 'c.p_senha_incorreta')) }
        return (& $falha $r.Erro)
    }
    if ($cred.Lembrar -and -not $lembrada) { [void](Save-SenhaLembrada -HostAlvo $HostAlvo -Usuario $cred.Usuario -Senha $cred.Senha) }
    Write-LogConectar 'celular pareado'
    return [pscustomobject]@{ Ok = $true; Erro = '' }
}

# Lista de PCs do dialogo: "Este PC" primeiro, depois os peers (online primeiro, ordem do Tailscale).
function Get-PcsParaCelular {
    param($Ts)
    $l = @()
    $nomeEste = if ($Ts.NomeEsteMicro) { [string]$Ts.NomeEsteMicro } else { '' }
    $ipEste = if ($Ts.IpEsteMicro) { [string]$Ts.IpEsteMicro } else { '' }
    $txt = if ($nomeEste -and $ipEste) { T 'c.pc_este' $nomeEste $ipEste } else { T 'c.grp_este_pc' }
    $l += [pscustomobject]@{ Texto = $txt; HostAlvo = '127.0.0.1'; Ip = $ipEste; EsteMicro = $true; Alias = @($ipEste) }
    foreach ($p in $Ts.Peers) {
        $ip = if ($p.IP) { [string]$p.IP } else { [string]$p.Valor }
        $l += [pscustomobject]@{ Texto = [string]$p.Texto; HostAlvo = [string]$p.Valor; Ip = $ip; EsteMicro = $false; Alias = @() }
    }
    return $l
}

function Update-IpParear {
    $u = $Script:UP
    $pc = $Script:ParPcs[[Math]::Max(0, $u.Combo.SelectedIndex)]
    if ($pc.Ip) {
        $u.Ip.Text = $pc.Ip; $u.Copiar.Enabled = $true
        try { $novo = New-QrBitmap -Texto $pc.Ip -Lado 148 } catch { $novo = $null }
    } else {
        $u.Ip.Text = (T 'c.pc_ip_indisp'); $u.Copiar.Enabled = $false; $novo = $null
    }
    $velho = $u.Qr.Image; $u.Qr.Image = $novo
    if ($velho) { $velho.Dispose() }
    $u.Copiar.Text = (T 'g.copiar')
}

function Set-StatusParear {
    param([string]$Texto, [string]$Tipo = 'info')
    $cor = switch ($Tipo) { 'erro' { [Drawing.Color]::FromArgb(190, 30, 45) } 'ok' { [Drawing.Color]::FromArgb(20, 130, 60) } default { [Drawing.Color]::FromArgb(60, 60, 60) } }
    $Script:UP.Status.ForeColor = $cor; $Script:UP.Status.Text = $Texto
    [System.Windows.Forms.Application]::DoEvents()
}

function Invoke-ParearCelularUI {
    $u = $Script:UP
    $pin = $u.Pin.Text.Trim()
    if ($pin -notmatch '^\d{4}$') { Set-StatusParear (T 'c.pc_pin_invalido') 'erro'; $u.Pin.Focus() | Out-Null; return }
    $pc = $Script:ParPcs[[Math]::Max(0, $u.Combo.SelectedIndex)]
    $u.Parear.Enabled = $false; $u.Combo.Enabled = $false
    try {
        $r = Invoke-ParearCelular -HostAlvo $pc.HostAlvo -Pin $pin -HostsSenha $pc.Alias `
            -Status { param($m) Set-StatusParear $m } -Escolher { param($c) Show-EscolhaCelular $c }
        if ($r.Ok) { Set-StatusParear (T 'c.pc_ok') 'ok'; $u.Pin.Text = '' }
        elseif (-not $r.Erro) { Set-StatusParear (T 'c.cancelado') 'erro' }
        else { Set-StatusParear (T 'c.nao_pareou' $r.Erro (Get-ArqLogConectar)) 'erro' }
    } catch {
        Write-LogConectar ("erro inesperado (celular): " + $_.Exception.Message)
        Set-StatusParear ((T 'c.erro_inesperado') + ' ' + $_.Exception.Message) 'erro'
    } finally { $u.Parear.Enabled = $true; $u.Combo.Enabled = $true }
}

function New-JanelaParearCelular {
    param($Ts)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $azul = [Drawing.Color]::FromArgb(31, 111, 235)
    $f = New-Object System.Windows.Forms.Form
    $f.Text = (T 'c.pc_titulo')
    $f.StartPosition = 'CenterParent'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(520, 560); $f.Font = New-Object Drawing.Font('Segoe UI', 10)
    $f.BackColor = [Drawing.Color]::FromArgb(246, 248, 250)

    $passos = New-Object System.Windows.Forms.Label; $passos.Text = (T 'c.pc_passos'); $passos.SetBounds(24, 14, 472, 122)
    $lp = New-Object System.Windows.Forms.Label; $lp.Text = (T 'c.pc_lbl_pc'); $lp.SetBounds(24, 142, 472, 22)
    $cb = New-Object System.Windows.Forms.ComboBox; $cb.DropDownStyle = 'DropDownList'; $cb.SetBounds(24, 166, 472, 28)

    $gb = New-Object System.Windows.Forms.GroupBox; $gb.Text = (T 'c.pc_grp_ip'); $gb.SetBounds(24, 206, 472, 176)
    $lip = New-Object System.Windows.Forms.Label; $lip.SetBounds(14, 34, 280, 44)
    $lip.Font = New-Object Drawing.Font('Segoe UI Semibold', 20); $lip.ForeColor = $azul
    $btCop = New-Object System.Windows.Forms.Button; $btCop.Text = (T 'g.copiar'); $btCop.SetBounds(14, 90, 130, 30); $btCop.FlatStyle = 'System'
    $dicaIp = New-Object System.Windows.Forms.Label; $dicaIp.Text = (T 'c.pc_dica_ip'); $dicaIp.ForeColor = [Drawing.Color]::Gray
    $dicaIp.Font = New-Object Drawing.Font('Segoe UI', 8.5); $dicaIp.SetBounds(14, 128, 280, 40)
    $qr = New-Object System.Windows.Forms.PictureBox; $qr.SetBounds(306, 18, 154, 154); $qr.SizeMode = 'CenterImage'; $qr.BackColor = [Drawing.Color]::White
    $gb.Controls.AddRange(@($lip, $btCop, $dicaIp, $qr))

    $lpin = New-Object System.Windows.Forms.Label; $lpin.Text = (T 'c.pc_lbl_pin'); $lpin.SetBounds(24, 396, 472, 22)
    $tp = New-Object System.Windows.Forms.TextBox; $tp.SetBounds(24, 422, 130, 40); $tp.MaxLength = 4
    $tp.Font = New-Object Drawing.Font('Segoe UI Semibold', 18); $tp.TextAlign = 'Center'
    $btPar = New-Object System.Windows.Forms.Button; $btPar.Text = (T 'c.pc_btn_parear'); $btPar.SetBounds(168, 420, 328, 44)
    $btPar.FlatStyle = 'Flat'; $btPar.BackColor = $azul; $btPar.ForeColor = 'White'; $btPar.FlatAppearance.BorderSize = 0
    $btPar.Font = New-Object Drawing.Font('Segoe UI Semibold', 12); $btPar.Cursor = 'Hand'
    $st = New-Object System.Windows.Forms.Label; $st.SetBounds(24, 474, 472, 40); $st.ForeColor = [Drawing.Color]::FromArgb(60, 60, 60)
    $btFechar = New-Object System.Windows.Forms.Button; $btFechar.Text = (T 'g.fechar'); $btFechar.SetBounds(396, 518, 100, 32); $btFechar.FlatStyle = 'System'
    $btFechar.DialogResult = 'Cancel'
    $f.Controls.AddRange(@($passos, $lp, $cb, $gb, $lpin, $tp, $btPar, $st, $btFechar))
    $f.AcceptButton = $btPar; $f.CancelButton = $btFechar

    $Script:ParPcs = @(Get-PcsParaCelular -Ts $Ts)
    foreach ($p in $Script:ParPcs) { [void]$cb.Items.Add($p.Texto) }
    $cb.SelectedIndex = 0
    $Script:UP = @{ Form = $f; Combo = $cb; Ip = $lip; Copiar = $btCop; Qr = $qr; Pin = $tp; Parear = $btPar; Status = $st }

    $tp.Add_KeyPress({ param($s, $e) if (-not [char]::IsControl($e.KeyChar) -and -not [char]::IsDigit($e.KeyChar)) { $e.Handled = $true } })
    $cb.Add_SelectedIndexChanged({ Update-IpParear })
    $btCop.Add_Click({
        $ip = [string]$Script:UP.Ip.Text
        try { [System.Windows.Forms.Clipboard]::SetText($ip) } catch { try { $ip | & "$env:SystemRoot\System32\clip.exe" } catch { return } }
        $Script:UP.Copiar.Text = (T 'g.copiado')
    })
    $btPar.Add_Click({ Invoke-ParearCelularUI })
    $f.Add_FormClosed({ try { if ($Script:UP.Qr.Image) { $Script:UP.Qr.Image.Dispose() } } catch { } })
    Update-IpParear
    return $f
}

function Show-ParearCelular {
    if ($Script:ModoDemo) { return }
    $ts = Get-TailscaleStatus
    $f = New-JanelaParearCelular -Ts $ts
    if ($ts.Estado -ne 'Running') { Set-StatusParear (T 'c.ts_desconectado') 'erro' }
    [void]$f.ShowDialog($Script:UI.Form)
    $f.Dispose()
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
    $f.Text = (T 'c.janela_titulo')
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedSingle'; $f.MaximizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(520, 586); $f.Font = $fonte
    $f.BackColor = [Drawing.Color]::FromArgb(246, 248, 250)

    $topo = New-Object System.Windows.Forms.Panel; $topo.Dock = 'Top'; $topo.Height = 74; $topo.BackColor = $azul
    $t1 = New-Object System.Windows.Forms.Label; $t1.Text = (T 'c.janela_titulo'); $t1.ForeColor = 'White'
    $t1.Font = New-Object Drawing.Font('Segoe UI Semibold', 17); $t1.SetBounds(20, 10, 480, 34)
    $t2 = New-Object System.Windows.Forms.Label; $t2.Text = (T 'c.subtitulo'); $t2.ForeColor = [Drawing.Color]::FromArgb(220, 232, 255)
    $t2.SetBounds(22, 44, 480, 22)
    $topo.Controls.AddRange(@($t1, $t2))

    $lh = New-Object System.Windows.Forms.Label; $lh.Text = (T 'c.lbl_destino'); $lh.SetBounds(24, 92, 300, 22)
    $cbHost = New-Object System.Windows.Forms.ComboBox; $cbHost.DropDownStyle = 'DropDown'; $cbHost.SetBounds(24, 116, 380, 28)
    $btAtu = New-Object System.Windows.Forms.Button; $btAtu.Text = (T 'c.btn_atualizar'); $btAtu.SetBounds(414, 114, 82, 30); $btAtu.FlatStyle = 'System'
    $dica = New-Object System.Windows.Forms.Label; $dica.ForeColor = [Drawing.Color]::Gray
    $dica.Text = (T 'c.dica'); $dica.SetBounds(24, 148, 480, 22)

    $lr = New-Object System.Windows.Forms.Label; $lr.Text = (T 'c.lbl_res'); $lr.SetBounds(24, 186, 220, 22)
    $cbRes = New-Object System.Windows.Forms.ComboBox; $cbRes.DropDownStyle = 'DropDownList'; $cbRes.SetBounds(24, 210, 232, 28)
    [void]$cbRes.Items.AddRange($Script:OpcoesRes)
    $lf = New-Object System.Windows.Forms.Label; $lf.Text = (T 'c.lbl_fps'); $lf.SetBounds(276, 186, 220, 22)
    $cbFps = New-Object System.Windows.Forms.ComboBox; $cbFps.DropDownStyle = 'DropDownList'; $cbFps.SetBounds(276, 210, 220, 28)
    [void]$cbFps.Items.AddRange($Script:OpcoesFps)

    $btCon = New-Object System.Windows.Forms.Button; $btCon.Text = (T 'c.btn_conectar'); $btCon.SetBounds(24, 262, 472, 48)
    $btCon.FlatStyle = 'Flat'; $btCon.BackColor = $azul; $btCon.ForeColor = 'White'; $btCon.FlatAppearance.BorderSize = 0
    $btCon.Font = New-Object Drawing.Font('Segoe UI Semibold', 12); $btCon.Cursor = 'Hand'

    $st = New-Object System.Windows.Forms.Label; $st.SetBounds(24, 322, 472, 84); $st.ForeColor = [Drawing.Color]::FromArgb(60, 60, 60)

    # bloco "Este PC"
    $gb = New-Object System.Windows.Forms.GroupBox; $gb.Text = (T 'c.grp_este_pc'); $gb.SetBounds(24, 414, 472, 128)
    $lEste = New-Object System.Windows.Forms.Label; $lEste.SetBounds(14, 24, 444, 24); $lEste.Font = New-Object Drawing.Font('Segoe UI Semibold', 10.5)
    $btCop = New-Object System.Windows.Forms.Button; $btCop.Text = (T 'g.copiar'); $btCop.SetBounds(14, 52, 130, 28); $btCop.FlatStyle = 'System'; $btCop.Enabled = $false
    $btSen = New-Object System.Windows.Forms.Button; $btSen.Text = (T 'c.btn_trocar_senha'); $btSen.SetBounds(152, 52, 230, 28); $btSen.FlatStyle = 'System'
    $btCel = New-Object System.Windows.Forms.Button; $btCel.Text = (T 'c.btn_parear_celular'); $btCel.SetBounds(14, 88, 444, 28); $btCel.FlatStyle = 'System'
    $gb.Controls.AddRange(@($lEste, $btCop, $btSen, $btCel))

    $lkAtu = New-Object System.Windows.Forms.LinkLabel; $lkAtu.SetBounds(24, 552, 472, 22); $lkAtu.Visible = $false

    $f.Controls.AddRange(@($topo, $lh, $cbHost, $btAtu, $dica, $lr, $cbRes, $lf, $cbFps, $btCon, $st, $gb, $lkAtu))
    $f.AcceptButton = $btCon

    $Script:UI = @{ Form = $f; Host = $cbHost; Res = $cbRes; Fps = $cbFps; Conectar = $btCon; Atualizar = $btAtu; Status = $st; Azul = $azul
                    EstePc = $lEste; Copiar = $btCop; TrocarSenha = $btSen; ParearCelular = $btCel; LinkAtualizacao = $lkAtu }

    if (-not $Script:ModoDemo) {
        $hist = Get-Historico
        $cbRes.SelectedItem = $hist.Resolucao; if ($cbRes.SelectedIndex -lt 0) { $cbRes.SelectedIndex = 0 }
        $cbFps.SelectedItem = $hist.Fps;       if ($cbFps.SelectedIndex -lt 0) { $cbFps.SelectedIndex = 0 }
        $cbHost.Text = $hist.Ultimo
    } else { $cbRes.SelectedIndex = 0; $cbFps.SelectedIndex = 0 }

    $btAtu.Add_Click({ try { Update-Peers } catch { Set-StatusUI ((T 'c.erro_atualizar') + ' ' + $_.Exception.Message) 'erro' } })
    $btCon.Add_Click({ Invoke-Conectar })
    $btCop.Add_Click({ Copy-EstePc })
    $btSen.Add_Click({ Invoke-TrocarSenha })
    $btCel.Add_Click({ try { Show-ParearCelular } catch { Set-StatusUI ((T 'c.erro_inesperado') + ' ' + $_.Exception.Message) 'erro' } })
    $lkAtu.Add_LinkClicked({ try { Start-Process ([string]$Script:UI.LinkAtualizacao.Tag) } catch { } })
    if (-not $Script:ModoDemo) {
        $f.Add_Shown({ try { Update-Peers } catch { }; try { Start-VerificarAtualizacao } catch { } })
    }
    return $f
}

function Set-StatusUI {
    param([string]$Texto, [string]$Tipo = 'info')
    $cor = switch ($Tipo) { 'erro' { [Drawing.Color]::FromArgb(190, 30, 45) } 'ok' { [Drawing.Color]::FromArgb(20, 130, 60) } default { [Drawing.Color]::FromArgb(60, 60, 60) } }
    $Script:UI.Status.ForeColor = $cor
    $Script:UI.Status.Text = $Texto
    [System.Windows.Forms.Application]::DoEvents()
}

# Aplica o estado do Tailscale na janela (lista de PCs, bloco "Este PC", mensagem de status).
function Show-EstadoTailscale {
    param($Ts, [string]$TextoAtual = '')
    $cb = $Script:UI.Host
    $Script:Mapa = @{}
    $cb.Items.Clear()
    foreach ($p in $Ts.Peers) { $Script:Mapa[$p.Texto] = $p.Valor; [void]$cb.Items.Add($p.Texto) }
    if (-not $Script:ModoDemo) {
        foreach ($h in (Get-Historico).Hosts) {
            if (-not ($Ts.Peers | Where-Object { $_.Valor -eq $h -or $_.HostName -eq $h })) { [void]$cb.Items.Add($h) }
        }
    }
    $cb.Text = $TextoAtual
    # bloco "Este PC"
    if ($Ts.NomeEsteMicro -and $Ts.IpEsteMicro) {
        $Script:TextoEstePc = '{0} ({1})' -f $Ts.NomeEsteMicro, $Ts.IpEsteMicro
        $Script:UI.EstePc.Text = ('{0}   {1}   {2}' -f $Ts.NomeEsteMicro, [char]0x2014, $Ts.IpEsteMicro)
        $Script:UI.Copiar.Enabled = $true
    } else {
        $Script:TextoEstePc = ''
        $Script:UI.EstePc.Text = (T 'c.estepc_indisponivel')
        $Script:UI.Copiar.Enabled = $false
    }
    $Script:UI.Copiar.Text = (T 'g.copiar')
    switch ($Ts.Estado) {
        'Running'      { if ($Ts.Peers.Count -eq 0) { Set-StatusUI (T 'c.peers_nenhum') } else { Set-StatusUI (T 'c.peers_n' $Ts.Peers.Count) } }
        'NeedsLogin'   { Set-StatusUI (T 'c.ts_login') 'erro' }
        'NaoInstalado' { Set-StatusUI (T 'c.ts_nao_instalado') 'erro' }
        'Stopped'      { Set-StatusUI (T 'c.ts_pausado') 'erro' }
        default        { Set-StatusUI (T 'c.ts_ilegivel') 'erro' }
    }
}

function Update-Peers {
    $ts = Get-TailscaleStatus
    Show-EstadoTailscale -Ts $ts -TextoAtual $Script:UI.Host.Text
}

function Copy-EstePc {
    if (-not $Script:TextoEstePc) { return }
    try { [System.Windows.Forms.Clipboard]::SetText($Script:TextoEstePc) }
    catch { try { $Script:TextoEstePc | & "$env:SystemRoot\System32\clip.exe" } catch { return } }
    $Script:UI.Copiar.Text = (T 'g.copiado')
}

# Eleva e roda "instalar.ps1 -SoSenha" (so a janela de senha + aplicar).
function Invoke-TrocarSenha {
    $inst = Join-Path $Script:DirApp 'instalar.ps1'
    if (-not (Test-Path $inst)) { Set-StatusUI (T 'c.senha_nao_instalada') 'erro'; return }
    try {
        $a = '-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -SoSenha -Idioma {1}' -f $inst, $Script:IdiomaAtual
        Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $a -Verb RunAs
        Set-StatusUI (T 'c.senha_abrindo')
    } catch { Set-StatusUI (T 'c.senha_uac') 'erro' }
}

# Aviso de versao nova: consulta a API do GitHub em segundo plano; qualquer falha e silenciosa.
function Start-VerificarAtualizacao {
    $url = 'https://api.github.com/repos/{0}/releases/latest' -f $Script:RepoGitHub
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($u)
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-RestMethod -Uri $u -Headers @{ 'User-Agent' = 'AcessoRemoto' } -TimeoutSec 5
        } catch { $null }
    }).AddArgument($url)
    $Script:Atu = @{ Ps = $ps; Async = $ps.BeginInvoke(); Inicio = Get-Date }
    $tm = New-Object System.Windows.Forms.Timer
    $tm.Interval = 700
    $Script:Atu.Timer = $tm
    $tm.Add_Tick({
        try {
            $a = $Script:Atu
            $expirou = (((Get-Date) - $a.Inicio).TotalSeconds -gt 15)
            if ($a.Async.IsCompleted -or $expirou) {
                $Script:Atu.Timer.Stop()
                if ($a.Async.IsCompleted) {
                    $res = @($a.Ps.EndInvoke($a.Async))
                    $aviso = Get-AvisoAtualizacao -Release ($res | Select-Object -First 1) -VersaoLocal $Script:Versao
                    if ($aviso) { Show-AvisoAtualizacao $aviso }
                }
                $a.Ps.Dispose()
            }
        } catch { try { $Script:Atu.Timer.Stop() } catch { } }
    })
    $tm.Start()
}

function Show-AvisoAtualizacao {
    param($Aviso)
    $l = $Script:UI.LinkAtualizacao
    $l.Text = (T 'c.nova_versao' $Aviso.Versao)
    $l.Tag = $Aviso.Url
    $l.Visible = $true
}

function Invoke-Conectar {
    $ui = $Script:UI
    $ui.Conectar.Enabled = $false
    try {
        $texto = $ui.Host.Text.Trim()
        if (-not $texto) { Set-StatusUI (T 'c.digite_host') 'erro'; return }
        $alvo = if ($Script:Mapa.ContainsKey($texto)) { $Script:Mapa[$texto] } else { $texto }
        $res = [string]$ui.Res.SelectedItem; $fps = [string]$ui.Fps.SelectedItem

        $moon = Find-Moonlight
        if (-not $moon) { Set-StatusUI (T 'c.sem_moonlight') 'erro'; return }

        if (Test-AlvoTailscale $alvo) {
            $ts = Get-TailscaleStatus
            if ($ts.Estado -ne 'Running') { Set-StatusUI (T 'c.ts_desconectado') 'erro'; return }
        }

        Set-StatusUI (T 'c.procurando' $alvo)
        if (-not (Test-HostAlcancavel -HostAlvo $alvo -Porta $Script:PortaHttp)) {
            $diag = Get-DiagnosticoHost -HostAlvo $alvo -Json (Get-TailscaleJsonBruto)
            Write-LogConectar ("sem resposta de {0}:{1} - diagnostico: {2}" -f $alvo, $Script:PortaHttp, $diag.Estado)
            Set-StatusUI (Get-MensagemSemResposta -Diagnostico $diag -HostAlvo $alvo) 'erro'; return
        }

        Set-StatusUI (T 'c.verificando_pareamento')
        if (-not (Test-MoonlightPareado -Exe $moon -HostAlvo $alvo)) {
            $r = Invoke-Pareamento -Exe $moon -HostAlvo $alvo -Status { param($m) Set-StatusUI $m }
            if ($r.Ok -and -not (Test-MoonlightPareado -Exe $moon -HostAlvo $alvo)) {
                $r = [pscustomobject]@{ Ok = $false; Erro = (T 'c.nao_reconheceu') }
                Write-LogConectar ('FALHA: ' + $r.Erro)
            }
            if (-not $r.Ok) {
                if (-not $r.Erro) { Set-StatusUI (T 'c.cancelado') 'erro'; return }
                Set-StatusUI (T 'c.nao_pareou' $r.Erro (Get-ArqLogConectar)) 'erro'; return
            }
            Set-StatusUI (T 'c.pareado_ok') 'ok'
        }

        $opc = Get-MoonlightOpcoes -Exe $moon
        $argsMl = Get-MoonlightStreamArgs -HostAlvo $alvo -App 'Desktop' -Resolucao $res -Fps $fps -Opcoes $opc -ResNativa (Get-ResolucaoNativa)
        Save-Historico -HostNovo $texto -Resolucao $res -Fps $fps
        Set-StatusUI (T 'c.conectando') 'ok'
        Start-Process -FilePath $moon -ArgumentList $argsMl | Out-Null
    } catch {
        Set-StatusUI ((T 'c.erro_inesperado') + ' ' + $_.Exception.Message) 'erro'
    } finally { $ui.Conectar.Enabled = $true }
}

# ------------------------------------------------------------ demonstracao (dados ficticios)
function Invoke-Demo {
    param([string]$Png)
    $json = '{"BackendState":"Running","Self":{"HostName":"escritorio","DNSName":"escritorio.exemplo.ts.net.","TailscaleIPs":["100.101.102.103","fd7a:115c:a1e0::1"],"Online":true},' +
            '"Peer":{"nodekey:aaaa":{"HostName":"casa-sala","DNSName":"casa-sala.exemplo.ts.net.","TailscaleIPs":["100.101.102.104"],"Online":true},' +
            '"nodekey:bbbb":{"HostName":"notebook","DNSName":"notebook.exemplo.ts.net.","TailscaleIPs":["100.101.102.105"],"Online":false}}}'
    $ts = ConvertFrom-TailscaleStatus -Json $json
    if ($Tela -eq 'parear') {
        $f = New-JanelaParearCelular -Ts $ts
        $Script:UP.Pin.Text = '4821'
        if ($Png) { Save-FormPng -Form $f -Caminho $Png; Get-TextosForm $f | ForEach-Object { Write-Output ("TXT: " + $_) }; $f.Dispose(); Write-Output "OK: $Png" }
        else { [void]$f.ShowDialog() }
        return
    }
    $f = New-JanelaConectar
    Show-EstadoTailscale -Ts $ts -TextoAtual ($ts.Peers[0].Texto)
    Show-AvisoAtualizacao ([pscustomobject]@{ Versao = '1.3.0'; Url = 'https://github.com/otosco/AcessoRemoto/releases/latest' })
    if ($Png) { Save-FormPng -Form $f -Caminho $Png; Get-TextosForm $f | ForEach-Object { Write-Output ("TXT: " + $_) }; $f.Dispose(); Write-Output "OK: $Png" }
    else { [void]$f.ShowDialog() }
}

if ($SomenteFuncoes) { return }

try {
    Add-Type -AssemblyName System.Windows.Forms
    if ($Demo) { Invoke-Demo -Png $Captura; return }
    $janela = New-JanelaConectar
    if ($TesteSemJanela) {
        $n = $janela.Controls.Count
        $janela.Dispose()
        Write-Output ("OK: formulário montado ({0} controles) e descartado." -f $n)
        return
    }
    [void]$janela.ShowDialog()
} catch {
    if ($Demo -or $TesteSemJanela) { Write-Output ('ERRO: ' + $_.Exception.Message + ' @ ' + $_.ScriptStackTrace); exit 1 }
    try { Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.MessageBox]::Show(((T 'c.erro_abrir') + "`n" + $_.Exception.Message), (T 'c.janela_titulo'), 'OK', 'Error') } catch { }
    exit 1
}
