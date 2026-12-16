#requires -Version 5.1
<#
  Conectar a outro PC - janela simples: o usuário digita o nome/IP Tailscale e conecta (Moonlight -> Sunshine).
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

function Send-PinSunshine {
    param([string]$HostAlvo, [string]$Pin, [string]$Usuario, [string]$Senha, [string]$NomeMicro)
    try {
        Enable-SslIgnorar
        $basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${Usuario}:${Senha}"))
        $uri = "https://${HostAlvo}:{0}/api/pin" -f $Script:PortaPainel
        $hdr = @{ Authorization = "Basic $basic" }
        $dados = @{ pin = $Pin; name = $NomeMicro }

        # Sunshine novo: o PIN precisa do id do pedido pendente (GET /api/pin -> pairings[]).
        # Sunshine antigo: GET nao lista pedidos e o POST vai so com pin + name.
        $idPedido = $null
        $listou = $false
        for ($i = 0; $i -lt 8 -and -not $idPedido; $i++) {
            try {
                $lista = Invoke-RestMethod -Method Get -Uri $uri -Headers $hdr -TimeoutSec 10
            } catch {
                $cod = 0; try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
                Write-LogConectar ("GET /api/pin falhou (HTTP {0}): {1}" -f $cod, $_.Exception.Message)
                if ($cod -eq 401) { return [pscustomobject]@{ Ok = $false; Erro = 'Usuário ou senha do painel incorretos.' } }
                break
            }
            if ($null -eq $lista -or -not ($lista.PSObject.Properties.Name -contains 'pairings')) {
                Write-LogConectar ("GET /api/pin sem lista de pedidos (Sunshine antigo?): " + ($lista | ConvertTo-Json -Compress -Depth 4))
                break
            }
            $listou = $true
            $pedidos = @($lista.pairings)
            $meusIps = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object IPAddress)
            Write-LogConectar ("tentativa {0}: pedidos={1} meus IPs={2}" -f ($i + 1), ($pedidos | ConvertTo-Json -Compress -Depth 4), ($meusIps -join ','))
            $alvo = $pedidos | Where-Object { $meusIps -contains $_.address } | Select-Object -Last 1
            if (-not $alvo -and $pedidos.Count -eq 1) { $alvo = $pedidos[0] }
            if ($alvo) { $idPedido = $alvo.id } else { Start-Sleep -Milliseconds 750 }
        }
        if ($listou -and -not $idPedido) { return [pscustomobject]@{ Ok = $false; Erro = 'O pedido de pareamento não apareceu no Sunshine do outro PC.' } }
        if ($idPedido) { $dados['pairing_id'] = $idPedido }

        $corpo = $dados | ConvertTo-Json -Compress
        Write-LogConectar ("POST /api/pin: " + $corpo)
        $resp = Invoke-RestMethod -Method Post -Uri $uri -Headers $hdr -ContentType 'application/json' -Body $corpo -TimeoutSec 15
        Write-LogConectar ("resposta: " + ($resp | ConvertTo-Json -Compress -Depth 4))
        if ($resp.status -eq $true) { return [pscustomobject]@{ Ok = $true; Erro = '' } }
        return [pscustomobject]@{ Ok = $false; Erro = 'O Sunshine recusou o PIN.' }
    } catch {
        Write-LogConectar ("erro ao enviar o PIN: {0} {1}" -f $_.Exception.Message, $_.ErrorDetails.Message)
        return [pscustomobject]@{ Ok = $false; Erro = $_.Exception.Message }
    }
}

# ------------------------------------------------------------ diálogos
function Show-Credenciais {
    # Retorna @{Usuario;Senha}, 'NAVEGADOR' ou $null (cancelou)
    param([string]$HostAlvo)
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Pareamento - painel do Sunshine'
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(420, 250); $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.TopMost = $true
    $l = New-Object System.Windows.Forms.Label
    $l.Text = "Primeira conexão com $HostAlvo.`nDigite o usuário e a senha do painel do Sunshine DAQUELE PC (criados no primeiro acesso ao painel dele)."
    $l.SetBounds(16, 12, 388, 62)
    $lu = New-Object System.Windows.Forms.Label; $lu.Text = 'Usuário'; $lu.SetBounds(16, 82, 100, 22)
    $tu = New-Object System.Windows.Forms.TextBox; $tu.SetBounds(120, 79, 284, 26)
    $ls = New-Object System.Windows.Forms.Label; $ls.Text = 'Senha'; $ls.SetBounds(16, 116, 100, 22)
    $ts = New-Object System.Windows.Forms.TextBox; $ts.SetBounds(120, 113, 284, 26); $ts.UseSystemPasswordChar = $true
    $ok = New-Object System.Windows.Forms.Button; $ok.Text = 'Parear'; $ok.SetBounds(228, 160, 84, 32); $ok.DialogResult = 'OK'
    $ca = New-Object System.Windows.Forms.Button; $ca.Text = 'Cancelar'; $ca.SetBounds(320, 160, 84, 32); $ca.DialogResult = 'Cancel'
    $nv = New-Object System.Windows.Forms.Button; $nv.Text = 'Prefiro digitar o PIN no navegador'; $nv.SetBounds(16, 205, 388, 30); $nv.DialogResult = 'Retry'
    $f.Controls.AddRange(@($l, $lu, $tu, $ls, $ts, $ok, $ca, $nv))
    $f.AcceptButton = $ok; $f.CancelButton = $ca
    $d = $f.ShowDialog()
    $res = $null
    if ($d -eq 'OK' -and $tu.Text) { $res = @{ Usuario = $tu.Text; Senha = $ts.Text } }
    elseif ($d -eq 'Retry') { $res = 'NAVEGADOR' }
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

function Show-PinNavegador {
    # Abre o painel no navegador e mostra o PIN em destaque; espera o pareamento terminar.
    param([string]$HostAlvo, [string]$Pin, $ProcPar)
    try { Start-Process ("https://${HostAlvo}:{0}/pin" -f $Script:PortaPainel) } catch { }
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Digite este PIN no painel do Sunshine'
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(440, 250); $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.TopMost = $true
    $l1 = New-Object System.Windows.Forms.Label
    $l1.Text = "No navegador que abriu (painel de $HostAlvo), entre com o usuário/senha do painel, digite o PIN abaixo e um nome de dispositivo. Se aparecer 'Erro de Proteção CSRF', feche e use a opção com usuário/senha."
    $l1.SetBounds(16, 12, 408, 66)
    $lp = New-Object System.Windows.Forms.Label
    $lp.Text = $Pin; $lp.Font = New-Object Drawing.Font('Segoe UI', 44, [Drawing.FontStyle]::Bold)
    $lp.ForeColor = [Drawing.Color]::FromArgb(31, 111, 235); $lp.TextAlign = 'MiddleCenter'; $lp.SetBounds(16, 82, 408, 84)
    $bt = New-Object System.Windows.Forms.Button; $bt.Text = 'Cancelar'; $bt.SetBounds(166, 190, 108, 34); $bt.DialogResult = 'Cancel'
    $f.Controls.AddRange(@($l1, $lp, $bt)); $f.CancelButton = $bt
    $f.Show()
    $cancel = { -not $f.Visible -or $f.IsDisposed -or $f.DialogResult -eq 'Cancel' }
    $fim = Wait-Processo -Proc $ProcPar -TimeoutSeg 180 -Cancelado $cancel
    try { $f.Close(); $f.Dispose() } catch { }
    return $fim
}

# ------------------------------------------------------------ pareamento
function Invoke-Pareamento {
    param([string]$Exe, [string]$HostAlvo, [scriptblock]$Status)
    $pin = '{0:D4}' -f (Get-Random -Minimum 0 -Maximum 10000)
    & $Status 'Iniciando o pareamento...'
    $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
    $p = Start-Process -FilePath $Exe -ArgumentList ('pair "{0}" --pin {1}' -f $HostAlvo, $pin) -WindowStyle Hidden -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
    $null = $p.Handle
    Write-LogConectar ("=== pareamento com {0}: Moonlight pair iniciado (pid {1}) com PIN {2}" -f $HostAlvo, $p.Id, $pin)
    try {
        Start-Sleep -Seconds 2
        $cred = Show-Credenciais -HostAlvo $HostAlvo
        if ($null -eq $cred) { Write-LogConectar 'usuario cancelou'; try { $p.Kill() } catch { }; return $false }
        Write-LogConectar ("credenciais informadas; pair ainda rodando={0}" -f (-not $p.HasExited))
        $enviado = $false
        if ($cred -is [hashtable]) {
            & $Status 'Enviando o PIN ao Sunshine do outro PC...'
            $r = Send-PinSunshine -HostAlvo $HostAlvo -Pin $pin -Usuario $cred.Usuario -Senha $cred.Senha -NomeMicro $env:COMPUTERNAME
            if ($r.Ok) { $enviado = $true } else { & $Status ("Não deu para enviar o PIN automaticamente ({0}). Vamos pelo navegador." -f $r.Erro) }
        }
        if ($enviado) { $terminou = Wait-Processo -Proc $p -TimeoutSeg 45 }
        else { $terminou = Show-PinNavegador -HostAlvo $HostAlvo -Pin $pin -ProcPar $p }
        if (-not $terminou) { try { $p.Kill() } catch { } }
        $codigo = if ($p.HasExited) { $p.ExitCode } else { 'nao terminou' }
        Write-LogConectar ("Moonlight pair terminou={0} codigo={1}" -f $terminou, $codigo)
        Write-LogConectar ("saida do pair: " + (((Get-Content -LiteralPath $o, $e -ErrorAction SilentlyContinue) | Where-Object { $_ -match '(?i)pair|error|fail|erro|pin' } | Select-Object -Last 12) -join ' || '))
        if (-not $terminou) { return $false }
        return ($p.ExitCode -eq 0)
    } finally { Remove-Item $o, $e -Force -ErrorAction SilentlyContinue }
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
            $ok = Invoke-Pareamento -Exe $moon -HostAlvo $alvo -Status { param($m) Set-StatusUI $m }
            if (-not $ok -or -not (Test-MoonlightPareado -Exe $moon -HostAlvo $alvo)) {
                Set-StatusUI 'Não foi possível parear. Confira usuário/senha do painel do outro PC e tente de novo.' 'erro'; return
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
