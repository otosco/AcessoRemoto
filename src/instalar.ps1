#requires -Version 5.1
<#
  Acesso Remoto - instalador (host + cliente): Sunshine + Moonlight + Tailscale.
  Idempotente: pode ser executado quantas vezes quiser.
  Abre uma janela (WinForms) com as etapas; use -SemJanela para o modo console.
  Parametros:
    -MonitorVirtual      instala o monitor virtual sem perguntar
    -SemMonitorVirtual   pula o monitor virtual sem perguntar
    -SenhaAcesso <senha> define a "senha de acesso" (usuario fixo "acesso") sem perguntar (uso nao interativo)
    -SemJanela           modo console (sem janela)
    -SoSenha             so troca a senha de acesso (abre a janela de senha e aplica); usado pelo Conectar
    -Idioma pt|en|es     forca o idioma (padrao: o do Windows; tambem ACESSOREMOTO_LANG)
    -Demo <tela>         monta uma janela com dados ficticios (opcoes|progresso|final|senha); nao instala nada
    -Captura <arquivo>   com -Demo: grava a janela num PNG e sai
    -SomenteFuncoes      so carrega as funcoes (usado nos testes)
#>
param(
    [switch]$MonitorVirtual,
    [switch]$SemMonitorVirtual,
    [string]$SenhaAcesso = '',
    [switch]$SemJanela,
    [switch]$SoSenha,
    [string]$Idioma = '',
    [string]$Demo = '',
    [string]$Captura = '',
    [switch]$SomenteFuncoes
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

. (Join-Path $PSScriptRoot 'idioma.ps1')
. (Join-Path $PSScriptRoot 'comum.ps1')
Set-Idioma $Idioma
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$Script:PastaDados   = Join-Path $env:ProgramData 'AcessoRemoto'
$Script:ArqLog       = Join-Path $Script:PastaDados 'instalar.log'
$Script:SunshineDir  = Join-Path $env:ProgramFiles 'Sunshine'
$Script:SunshineConf = Join-Path $Script:SunshineDir 'config\sunshine.conf'
$Script:TailscaleExe = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
$Script:DestinoApp   = Join-Path $env:ProgramFiles 'AcessoRemoto'
$Script:Versao       = Get-VersaoApp
$Script:UsuarioAcesso = 'acesso'
$Script:PortaPainel  = 47990
$Script:NomeRegraPainel ='AcessoRemoto - Painel Sunshine so via Tailscale'
$Script:ChaveDesinstalar = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\AcessoRemoto'
$Script:TotalEtapas  = 8
$Script:Falhas  = New-Object System.Collections.ArrayList
$Script:Avisos  = New-Object System.Collections.ArrayList
$Script:UI = $null            # tabela com os controles da janela (modo janela)
$Script:SemArquivoLog = $false
$Script:EtapaAtual = 0
$Script:EtapaFalhas0 = 0
$Script:EtapaAvisos0 = 0
$Script:PularLogin = $false
$Script:Cancelou = $false
$Script:Escolheu = $false

$Script:Azul = [Drawing.Color]::FromArgb(31, 111, 235)
$Script:Vermelho = [Drawing.Color]::FromArgb(190, 30, 45)
$Script:Verde = [Drawing.Color]::FromArgb(20, 130, 60)
$Script:Ambar = [Drawing.Color]::FromArgb(180, 110, 0)

# ---------------------------------------------------------------- log / mensagens
function Escrever-Log {
    param([string]$Texto, [string]$Cor = 'Gray', [switch]$SoLog)
    $linha = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Texto
    if (-not $Script:SemArquivoLog) {
        try {
            if (-not (Test-Path $Script:PastaDados)) { New-Item -ItemType Directory -Path $Script:PastaDados -Force | Out-Null }
            Add-Content -LiteralPath $Script:ArqLog -Value $linha -Encoding UTF8
        } catch { }
    }
    if ($SoLog) { return }
    if ($Script:UI) {
        try { $Script:UI.Detalhes.AppendText($Texto + "`r`n"); [System.Windows.Forms.Application]::DoEvents() } catch { }
    } else { Write-Host $Texto -ForegroundColor $Cor }
}

function Etapa {
    param([int]$N, [int]$Total, [string]$Titulo)
    Fechar-EtapaAtual
    $Script:EtapaAtual = $N
    $Script:EtapaFalhas0 = $Script:Falhas.Count
    $Script:EtapaAvisos0 = $Script:Avisos.Count
    if (-not $Script:UI) { Write-Host '' }
    Escrever-Log ("[{0}/{1}] {2}" -f $N, $Total, $Titulo) 'Cyan'
    if ($Script:UI) {
        Set-IconeEtapa $N 'andando'
        $Script:UI.Barra.Value = [int][Math]::Min(100, [Math]::Floor(($N - 1) * 100 / $Total))
        Set-StatusUi $Titulo
    }
}
function Fechar-EtapaAtual {
    if ($Script:EtapaAtual -le 0) { return }
    $est = 'ok'
    if ($Script:Falhas.Count -gt $Script:EtapaFalhas0) { $est = 'falha' }
    elseif ($Script:Avisos.Count -gt $Script:EtapaAvisos0) { $est = 'aviso' }
    if ($Script:UI) { Set-IconeEtapa $Script:EtapaAtual $est }
    $Script:EtapaAtual = 0
}
function Ok    { param([string]$t) Escrever-Log ("    {0}: {1}" -f (T 'g.ok'), $t) 'Green' }
function Info  { param([string]$t) Escrever-Log ("    $t") 'Gray' }
function Aviso { param([string]$t) Escrever-Log ("    {0}: {1}" -f (T 'g.aviso'), $t) 'Yellow'; [void]$Script:Avisos.Add($t) }
function Falha { param([string]$t) Escrever-Log ("    {0}: {1}" -f (T 'g.erro'), $t) 'Red';    [void]$Script:Falhas.Add($t) }

function Set-StatusUi {
    param([string]$Texto)
    if ($Script:UI) { $Script:UI.Status.Text = $Texto; [System.Windows.Forms.Application]::DoEvents() }
}

# ------------------------------------------------------- funcoes puras / testaveis
# Detecta a GPU real (ignora adaptadores virtuais). Aceita uma lista para teste.
function Get-GpuReal {
    param($Controladores = $null)
    if ($null -eq $Controladores) { $Controladores = @(Get-CimInstance Win32_VideoController) }
    $reais = @($Controladores | Where-Object {
        $_.Name -and $_.Name -notmatch 'Virtual|Basic|Parsec|Remote|Hyper-V|Mirage|Indirect|IddCx|MttVDD|DisplayLink'
    })
    foreach ($par in @(@('NVIDIA', 'NVIDIA|GeForce|Quadro|RTX|GTX'), @('AMD', 'AMD|Radeon|ATI '), @('Intel', 'Intel'))) {
        $g = $reais | Where-Object { $_.Name -match $par[1] } | Select-Object -First 1
        if ($g) { return [pscustomobject]@{ Fabricante = $par[0]; Nome = $g.Name } }
    }
    return [pscustomobject]@{ Fabricante = 'Desconhecida'; Nome = ($reais | Select-Object -First 1 | ForEach-Object { $_.Name }) }
}

# Chaves de encoder do Sunshine por fabricante.
function Get-SunshineChaves {
    param([string]$Fabricante)
    $c = [ordered]@{}
    switch ($Fabricante) {
        'NVIDIA' { $c['encoder'] = 'nvenc'; $c['nvenc_preset'] = '1'; $c['nvenc_twopass'] = 'disabled' }
        'AMD'    { $c['encoder'] = 'amdvce'; $c['amd_usage'] = 'ultralowlatency'; $c['amd_rc'] = 'cbr' }
        'Intel'  { $c['encoder'] = 'quicksync'; $c['qsv_preset'] = 'veryfast' }
    }
    return $c
}

# Acrescenta ao sunshine.conf SOMENTE as chaves que ainda nao existem.
# Retorna a lista de chaves adicionadas (vazia se nada mudou).
function Merge-SunshineConf {
    param([string]$Caminho, [System.Collections.IDictionary]$Chaves)
    $linhas = @()
    if (Test-Path -LiteralPath $Caminho) { $linhas = @(Get-Content -LiteralPath $Caminho -Encoding UTF8) }
    $existentes = @{}
    foreach ($l in $linhas) {
        if ($l -match '^\s*([^#=\s][^=]*?)\s*=') { $existentes[$Matches[1].Trim().ToLowerInvariant()] = $true }
    }
    $adicionadas = @()
    $novas = @()
    foreach ($k in $Chaves.Keys) {
        if (-not $existentes.ContainsKey(([string]$k).ToLowerInvariant())) {
            $novas += ('{0} = {1}' -f $k, $Chaves[$k])
            $adicionadas += [string]$k
        }
    }
    if ($adicionadas.Count -gt 0) {
        $dir = Split-Path -Parent $Caminho
        if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $todas = @($linhas) + $novas
        [IO.File]::WriteAllLines($Caminho, [string[]]$todas, (New-Object Text.UTF8Encoding($false)))
    }
    return $adicionadas
}

# Origens do painel (CSRF) a partir do JSON de "tailscale status --json" (Self.TailscaleIPs/HostName/DNSName).
function Get-OrigensCsrf {
    param($Status, [int]$Porta = 47990)
    $nomes = @()
    if ($Status -and $Status.Self) {
        $nomes += @($Status.Self.TailscaleIPs | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' })
        if ($Status.Self.HostName) { $nomes += ([string]$Status.Self.HostName).ToLowerInvariant() }
        $dns = ([string]$Status.Self.DNSName).TrimEnd('.').ToLowerInvariant()
        if ($dns) { $nomes += $dns }
    }
    return @($nomes | Where-Object { $_ } | Select-Object -Unique | ForEach-Object { "https://{0}:{1}" -f $_, $Porta })
}

# Mescla origens em "csrf_allowed_origins = a,b,c" do sunshine.conf (lista separada por virgulas).
# Preserva as ja existentes, nao duplica (sem diferenciar maiusculas). Retorna as origens adicionadas.
function Merge-CsrfOrigens {
    param([string]$Caminho, [string[]]$Origens)
    $linhas = @()
    if (Test-Path -LiteralPath $Caminho) { $linhas = @(Get-Content -LiteralPath $Caminho -Encoding UTF8) }
    $idx = -1; $atual = ''
    for ($i = 0; $i -lt $linhas.Count; $i++) {
        if ($linhas[$i] -match '^\s*csrf_allowed_origins\s*=\s*(.*)$') { $idx = $i; $atual = $Matches[1]; break }
    }
    $existentes = @($atual -split ',' | ForEach-Object { $_.Trim().Trim('"') } | Where-Object { $_ })
    $vistos = @{}; foreach ($e in $existentes) { $vistos[$e.ToLowerInvariant()] = $true }
    $novas = @()
    foreach ($o in $Origens) {
        if ($o -and -not $vistos.ContainsKey($o.ToLowerInvariant())) { $vistos[$o.ToLowerInvariant()] = $true; $novas += $o }
    }
    if ($novas.Count -eq 0) { return @() }
    $linhaNova = 'csrf_allowed_origins = ' + ((@($existentes) + $novas) -join ',')
    if ($idx -ge 0) { $linhas[$idx] = $linhaNova } else { $linhas = @($linhas) + $linhaNova }
    $dir = Split-Path -Parent $Caminho
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllLines($Caminho, [string[]]$linhas, (New-Object Text.UTF8Encoding($false)))
    return $novas
}

# Usuario ja configurado no Sunshine (config\sunshine_state.json) ou $null.
function Get-UsuarioSunshine {
    param([string]$Arquivo = (Join-Path $Script:SunshineDir 'config\sunshine_state.json'))
    try {
        if (Test-Path -LiteralPath $Arquivo) {
            $j = Get-Content -LiteralPath $Arquivo -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.username) { return [string]$j.username }
        }
    } catch { }
    return $null
}

# Valida a senha de acesso: devolve '' se OK ou a mensagem de erro (no idioma atual).
function Test-SenhaAcessoValida {
    param([string]$Senha, [string]$Confirmacao = '')
    if ($Senha.Length -lt 6) { return (T 's.erro_curta') }
    if ($Senha.Contains('"')) { return (T 's.erro_aspas') }
    if ($PSBoundParameters.ContainsKey('Confirmacao') -and $Senha -cne $Confirmacao) { return (T 's.erro_diferentes') }
    return ''
}

# Grava as chaves do "Uninstall" do Windows (Configuracoes > Aplicativos). $Caminho e parametro para testar em HKCU.
function Set-RegistroDesinstalacao {
    param(
        [string]$Caminho = $Script:ChaveDesinstalar,
        [string]$Versao = $Script:Versao,
        [string]$Pasta = $Script:DestinoApp,
        [string]$Icone = ''
    )
    if (-not (Test-Path $Caminho)) { New-Item -Path $Caminho -Force | Out-Null }
    $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $cmd = '"{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}"' -f $ps, (Join-Path $Pasta 'desinstalar.ps1')
    if (-not $Icone) { $Icone = "$env:SystemRoot\System32\imageres.dll,109" }
    $str = @{
        DisplayName = 'Acesso Remoto'; DisplayVersion = $Versao; Publisher = 'AcessoRemoto'
        InstallLocation = $Pasta; DisplayIcon = $Icone; UninstallString = $cmd
        URLInfoAbout = 'https://github.com/otosco/AcessoRemoto'; InstallDate = (Get-Date -Format 'yyyyMMdd')
    }
    foreach ($k in $str.Keys) { Set-ItemProperty -Path $Caminho -Name $k -Value $str[$k] -Type String }
    Set-ItemProperty -Path $Caminho -Name 'NoModify' -Value 1 -Type DWord
    Set-ItemProperty -Path $Caminho -Name 'NoRepair' -Value 1 -Type DWord
}

# ------------------------------------------------------------------ portas e firewall do Sunshine
# Porta base do Sunshine: "port = N" no sunshine.conf (padrao 47989). Valor invalido/ausente -> 47989.
function Get-PortaBaseSunshine {
    param([string]$Arquivo = $Script:SunshineConf)
    $padrao = 47989
    try {
        if (Test-Path -LiteralPath $Arquivo) {
            foreach ($l in @(Get-Content -LiteralPath $Arquivo -Encoding UTF8)) {
                if ($l -match '^\s*port\s*=\s*"?(\d{1,5})"?\s*(#.*)?$') {
                    $n = [int]$Matches[1]
                    if ($n -ge 1030 -and $n -le 65500) { return $n }
                }
            }
        }
    } catch { }
    return $padrao
}

# Portas do Sunshine derivadas da porta base N (deslocamentos padrao, conforme a pagina de rede do proprio Sunshine):
#   TCP: N-5 (HTTPS), N (HTTP), N+1 (painel), N+21 (RTSP)   UDP: N+9 (video), N+10 (controle), N+11 (audio), N+13 (microfone), N+21
function Get-PortasSunshine {
    param([int]$PortaBase = 47989)
    return [pscustomobject]@{
        Base   = $PortaBase
        Tcp    = @(($PortaBase - 5), $PortaBase, ($PortaBase + 1), ($PortaBase + 21))
        Udp    = @(($PortaBase + 9), ($PortaBase + 10), ($PortaBase + 11), ($PortaBase + 13), ($PortaBase + 21))
        Painel = ($PortaBase + 1)
    }
}

# Parametros (para New-NetFirewallRule) das duas regras do Sunshine liberadas so para a faixa do Tailscale.
function Get-ParametrosRegrasSunshine {
    param([int]$PortaBase = 47989, [switch]$SoIPv4)
    $p = Get-PortasSunshine -PortaBase $PortaBase
    $remoto = @('100.64.0.0/10')
    if (-not $SoIPv4) { $remoto += 'fd7a:115c:a1e0::/48' }
    $regras = @()
    foreach ($def in @(@('TCP', $p.Tcp), @('UDP', $p.Udp))) {
        $regras += [pscustomobject]@{
            DisplayName   = ('AcessoRemoto - Sunshine {0} (Tailscale)' -f $def[0])
            Direction     = 'Inbound'
            Action        = 'Allow'
            Protocol      = $def[0]
            LocalPort     = @($def[1] | ForEach-Object { [string]$_ })
            RemoteAddress = $remoto
            Profile       = 'Any'
            Description   = ('Libera as portas {0} do Sunshine somente para a rede privada do Tailscale.' -f $def[0])
        }
    }
    return $regras
}

# "100.64.0.0/255.192.0.0" -> "100.64.0.0/10"; IPv6 em minusculas; sem barra = host (/32 ou /128 nao e acrescentado).
function ConvertTo-EnderecoNormalizado {
    param([string]$Endereco)
    $e = ([string]$Endereco).Trim().ToLowerInvariant()
    if ($e -match '^(\d+\.\d+\.\d+\.\d+)/(\d+\.\d+\.\d+\.\d+)$') {
        $bits = 0
        foreach ($o in ($Matches[2] -split '\.')) { $bits += ([Convert]::ToString([int]$o, 2).ToCharArray() | Where-Object { $_ -eq '1' }).Count }
        return ('{0}/{1}' -f $Matches[1], $bits)
    }
    return $e
}

# Assinatura comparavel de uma regra (parametros desejados ou o que o Windows devolve).
function Get-AssinaturaRegra {
    param([string]$Direction, [string]$Action, [string]$Protocol, [string[]]$LocalPort, [string[]]$RemoteAddress, [string]$Profile)
    $portas = @($LocalPort | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Sort-Object { $_.PadLeft(6, '0') })
    $rem = @($RemoteAddress | ForEach-Object { ConvertTo-EnderecoNormalizado $_ } | Where-Object { $_ } | Sort-Object)
    return ('{0}|{1}|{2}|{3}|{4}|{5}' -f $Direction.ToLowerInvariant(), $Action.ToLowerInvariant(), $Protocol.ToUpperInvariant(), ($portas -join ','), ($rem -join ','), $Profile.ToLowerInvariant())
}

# Cria/atualiza as regras do Sunshine (idempotente). Retorna uma lista de @{ Nome; Resultado = ja|criada|recriada|falhou; SoIPv4; Erro }.
function Set-RegrasFirewallSunshine {
    param([int]$PortaBase = 47989)
    $res = @()
    $v4 = $false
    foreach ($modelo in @(Get-ParametrosRegrasSunshine -PortaBase $PortaBase)) {
        $r = [pscustomobject]@{ Nome = $modelo.DisplayName; Resultado = 'falhou'; SoIPv4 = $false; Erro = '' }
        try {
            $alvo = $modelo
            if ($v4) { $alvo = @(Get-ParametrosRegrasSunshine -PortaBase $PortaBase -SoIPv4 | Where-Object { $_.DisplayName -eq $modelo.DisplayName })[0] }
            $existentes = @(Get-NetFirewallRule -DisplayName $modelo.DisplayName -ErrorAction SilentlyContinue)
            $igual = $false
            if ($existentes.Count -eq 1) {
                $e = $existentes[0]
                $pf = $e | Get-NetFirewallPortFilter
                $af = $e | Get-NetFirewallAddressFilter
                $atual = Get-AssinaturaRegra -Direction ([string]$e.Direction) -Action ([string]$e.Action) -Protocol ([string]$pf.Protocol) -LocalPort @($pf.LocalPort) -RemoteAddress @($af.RemoteAddress) -Profile ([string]$e.Profile)
                $desej = Get-AssinaturaRegra -Direction $alvo.Direction -Action $alvo.Action -Protocol $alvo.Protocol -LocalPort $alvo.LocalPort -RemoteAddress $alvo.RemoteAddress -Profile $alvo.Profile
                $igual = ($atual -eq $desej) -and ($e.Enabled -eq 'True')
            }
            if ($igual) { $r.Resultado = 'ja'; $res += $r; continue }
            if ($existentes.Count -gt 0) { $existentes | Remove-NetFirewallRule -ErrorAction Stop }
            $splat = @{
                DisplayName = $alvo.DisplayName; Direction = $alvo.Direction; Action = $alvo.Action; Protocol = $alvo.Protocol
                LocalPort = $alvo.LocalPort; RemoteAddress = $alvo.RemoteAddress; Profile = $alvo.Profile; Description = $alvo.Description
            }
            try {
                New-NetFirewallRule @splat -ErrorAction Stop | Out-Null
            } catch {
                if ($v4) { throw }
                Escrever-Log ("Regra {0} com IPv6 falhou ({1}); tentando so IPv4." -f $modelo.DisplayName, $_.Exception.Message) -SoLog
                $v4 = $true
                $alvo = @(Get-ParametrosRegrasSunshine -PortaBase $PortaBase -SoIPv4 | Where-Object { $_.DisplayName -eq $modelo.DisplayName })[0]
                $splat.RemoteAddress = $alvo.RemoteAddress
                New-NetFirewallRule @splat -ErrorAction Stop | Out-Null
            }
            $r.Resultado = $(if ($existentes.Count -gt 0) { 'recriada' } else { 'criada' })
            $r.SoIPv4 = $v4
        } catch { $r.Erro = $_.Exception.Message }
        $res += $r
    }
    return $res
}

# Produtos de seguranca de terceiros (ignora o Windows Defender / Firewall do Windows).
# -Firewalls / -Antivirus recebem objetos com DisplayName (do SecurityCenter2) ou, se nulos, sao consultados.
function Get-SegurancaTerceiros {
    param($Firewalls = $null, $Antivirus = $null)
    if ($null -eq $Firewalls) {
        try { $Firewalls = @(Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName FirewallProduct -ErrorAction Stop) } catch { $Firewalls = @() }
    }
    if ($null -eq $Antivirus) {
        try { $Antivirus = @(Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop) } catch { $Antivirus = @() }
    }
    $ignora = 'Windows Defender|Microsoft Defender|Windows Firewall|Firewall do Windows|Firewall de Windows'
    $f = @($Firewalls | ForEach-Object { [string]$_.displayName } | Where-Object { $_ -and $_ -notmatch $ignora } | Select-Object -Unique)
    $a = @($Antivirus | ForEach-Object { [string]$_.displayName } | Where-Object { $_ -and $_ -notmatch $ignora } | Select-Object -Unique)
    return [pscustomobject]@{ Firewalls = $f; Antivirus = $a }
}

# $true se algo aceita conexao TCP em 127.0.0.1:Porta.
function Test-PortaLocal {
    param([int]$Porta, [int]$TimeoutMs = 1500)
    $c = New-Object Net.Sockets.TcpClient
    try {
        $ar = $c.BeginConnect('127.0.0.1', $Porta, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $c.EndConnect($ar)
        return $c.Connected
    } catch { return $false } finally { $c.Close() }
}

# Espera ate todas as portas responderem (ou o tempo acabar). Retorna $true/$false.
function Wait-PortasLocais {
    param([int[]]$Portas, [int]$EsperaSeg = 60)
    $fim = (Get-Date).AddSeconds($EsperaSeg)
    do {
        $todas = $true
        foreach ($p in $Portas) { if (-not (Test-PortaLocal -Porta $p)) { $todas = $false; break } }
        if ($todas) { return $true }
        Wait-Ui 1000
    } while ((Get-Date) -lt $fim)
    return $false
}

# Ultimas linhas relevantes do log do Sunshine: erros/avisos recentes; sem eles, o final do arquivo.
function Get-LinhasLogSunshine {
    param([string]$Arquivo = (Join-Path $Script:SunshineDir 'config\sunshine.log'), [int]$Max = 12)
    if (-not (Test-Path -LiteralPath $Arquivo)) { return @() }
    $todas = @(Get-Content -LiteralPath $Arquivo -Tail 400 -Encoding UTF8 -ErrorAction SilentlyContinue)
    $rel = @($todas | Where-Object { $_ -match '(?i)\b(error|fatal|warning|failed|unable|could not)\b' })
    if ($rel.Count -eq 0) { $rel = $todas }
    return @($rel | Select-Object -Last $Max)
}

# ------------------------------------------------------------------ janela de senha
# Monta a janela da senha de acesso. Retorna @{Form; T1; T2; Erro; Ok}.
function New-FormSenha {
    param([bool]$TemCredenciais = $false)
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $f = New-Object System.Windows.Forms.Form
    $f.Text = (T 's.titulo')
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.TopMost = $true; $f.ClientSize = New-Object Drawing.Size(440, 270); $f.Font = New-Object Drawing.Font('Segoe UI', 10)
    $l = New-Object System.Windows.Forms.Label
    $txt = (T 's.intro')
    if ($TemCredenciais) { $txt += "`n" + (T 's.ja_existe') }
    $l.Text = $txt; $l.SetBounds(16, 12, 408, 74)
    $l1 = New-Object System.Windows.Forms.Label; $l1.Text = (T 's.senha'); $l1.SetBounds(16, 96, 150, 22)
    $t1 = New-Object System.Windows.Forms.TextBox; $t1.UseSystemPasswordChar = $true; $t1.SetBounds(170, 93, 254, 26)
    $l2 = New-Object System.Windows.Forms.Label; $l2.Text = (T 's.repita'); $l2.SetBounds(16, 130, 150, 22)
    $t2 = New-Object System.Windows.Forms.TextBox; $t2.UseSystemPasswordChar = $true; $t2.SetBounds(170, 127, 254, 26)
    $erro = New-Object System.Windows.Forms.Label; $erro.ForeColor = $Script:Vermelho; $erro.SetBounds(16, 164, 408, 44)
    $ok = New-Object System.Windows.Forms.Button; $ok.Text = (T 's.salvar'); $ok.SetBounds(232, 220, 90, 34)
    $ca = New-Object System.Windows.Forms.Button; $ca.Text = (T 'g.cancelar'); $ca.SetBounds(334, 220, 90, 34); $ca.DialogResult = 'Cancel'
    $f.Controls.AddRange(@($l, $l1, $t1, $l2, $t2, $erro, $ok, $ca)); $f.AcceptButton = $ok; $f.CancelButton = $ca
    return @{ Form = $f; T1 = $t1; T2 = $t2; Erro = $erro; Ok = $ok }
}

# Janela para escolher a senha de acesso. Retorna a senha ou '' (cancelou).
function Show-SenhaAcesso {
    param([bool]$TemCredenciais = $false)
    $j = New-FormSenha -TemCredenciais $TemCredenciais
    $f = $j.Form; $t1 = $j.T1; $t2 = $j.T2; $erro = $j.Erro; $ok = $j.Ok
    $ok.Add_Click({
        $m = Test-SenhaAcessoValida -Senha $t1.Text -Confirmacao $t2.Text
        if ($m) { $erro.Text = $m } else { $f.DialogResult = 'OK' }
    }.GetNewClosure())
    $f.Add_Shown({ $t1.Focus() | Out-Null }.GetNewClosure())
    $d = $f.ShowDialog()
    $r = if ($d -eq 'OK') { $t1.Text } else { '' }
    $f.Dispose()
    return $r
}

# ---- estado do Sunshine (sunshine_state.json): "sunshine.exe --creds" regrava o arquivo so com username/salt/password e
# perde "root" (uniqueid do host + named_devices = pareamentos). Guardamos o root antes e devolvemos depois.
function Get-RootEstadoSunshine {
    param([string]$Arquivo)
    try {
        if (-not (Test-Path -LiteralPath $Arquivo)) { return $null }
        $j = Get-Content -LiteralPath $Arquivo -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -ne $j -and ($j.PSObject.Properties.Name -contains 'root') -and $null -ne $j.root) { return $j.root }
    } catch { }
    return $null
}

# Devolve o JSON novo com o root antigo de volta, ou $null quando nao ha o que fazer (sem root antigo, JSON novo
# ilegivel ou que ja tem root).
function Merge-RootEstadoSunshine {
    param([string]$JsonNovo, $RootAntigo)
    if ($null -eq $RootAntigo) { return $null }
    try { $n = $JsonNovo | ConvertFrom-Json } catch { return $null }
    if ($null -eq $n -or $n -isnot [pscustomobject]) { return $null }
    if (($n.PSObject.Properties.Name -contains 'root') -and $null -ne $n.root) { return $null }
    $o = [ordered]@{ root = $RootAntigo }
    foreach ($p in $n.PSObject.Properties) { if ($p.Name -ne 'root') { $o[$p.Name] = $p.Value } }
    return ($o | ConvertTo-Json -Depth 20)
}

function Restore-RootEstadoSunshine {
    param([string]$Arquivo, $RootAntigo)
    try {
        if ($null -eq $RootAntigo -or -not (Test-Path -LiteralPath $Arquivo)) { return $false }
        $m = Merge-RootEstadoSunshine -JsonNovo (Get-Content -LiteralPath $Arquivo -Raw -Encoding UTF8) -RootAntigo $RootAntigo
        if (-not $m) { return $false }
        [IO.File]::WriteAllText($Arquivo, $m, (New-Object Text.UTF8Encoding($false)))
        return $true
    } catch { return $false }
}

# Dispositivo do monitor virtual ja presente? (HardwareID Root\MttVDD ou nome do driver; objetos de Get-PnpDevice)
function Test-VddInstalado {
    param($Dispositivos)
    foreach ($d in @($Dispositivos)) {
        if (-not $d) { continue }
        foreach ($h in @($d.HardwareID)) { if ($h -and ([string]$h) -match '(?i)MttVDD') { return $true } }
        foreach ($n in @($d.FriendlyName, $d.Name)) { if ($n -and ([string]$n) -match '(?i)Virtual Display Driver|MttVDD') { return $true } }
    }
    return $false
}

# Procura devcon.exe e MttVDD.inf, recursivamente, na pasta do pacote (o layout do release muda entre versoes).
# Prefere a pasta da arquitetura pedida (ARM64 ou x86/x64); sem ela, o primeiro achado. Retorna @{Devcon; Inf} (FileInfo ou $null).
function Find-ArquivosVdd {
    param([string]$Pasta, [string]$Arq = 'x86')
    $r = [pscustomobject]@{ Devcon = $null; Inf = $null }
    if (-not $Pasta -or -not (Test-Path -LiteralPath $Pasta)) { return $r }
    $padrao = if ($Arq -eq 'ARM64') { '(?i)[\\/]arm64[\\/]' } else { '(?i)[\\/](x86|x64|amd64)[\\/]' }
    $pior = if ($Arq -eq 'ARM64') { $null } else { '(?i)[\\/]arm64[\\/]' }
    $escolhe = {
        param($lista)
        $lista = @($lista)
        $bom = @($lista | Where-Object { $_.FullName -match $padrao })
        if ($bom.Count -gt 0) { return $bom[0] }
        $ok = @($lista | Where-Object { -not $pior -or $_.FullName -notmatch $pior })
        if ($ok.Count -gt 0) { return $ok[0] }
        if ($lista.Count -gt 0) { return $lista[0] }
        return $null
    }
    $r.Devcon = & $escolhe (Get-ChildItem -LiteralPath $Pasta -Recurse -Filter 'devcon.exe' -File -ErrorAction SilentlyContinue)
    $r.Inf = & $escolhe (Get-ChildItem -LiteralPath $Pasta -Recurse -Filter 'MttVDD.inf' -File -ErrorAction SilentlyContinue)
    return $r
}

# Aplica usuario+senha no Sunshine com "sunshine.exe --creds usuario senha" (servico parado durante a troca).
# Nunca registra a senha. Retorna $true se o comando terminou com codigo 0.
function Set-CredenciaisSunshine {
    param([string]$Usuario, [string]$Senha, [string]$ArquivoEstado = (Join-Path $Script:SunshineDir 'config\sunshine_state.json'))
    $exe = Join-Path $Script:SunshineDir 'sunshine.exe'
    if (-not (Test-Path $exe)) { throw (T 'i.sunshine_exe_ausente') }
    $svc = Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue
    $estavaRodando = ($svc -and $svc.Status -eq 'Running')
    if ($estavaRodando) { Stop-Service SunshineService -Force; Wait-Ui 2000 }
    try {
        $rootAntigo = Get-RootEstadoSunshine -Arquivo $ArquivoEstado
        if (Test-Path -LiteralPath $ArquivoEstado) { try { Copy-Item -LiteralPath $ArquivoEstado -Destination ($ArquivoEstado + '.bak') -Force } catch { } }
        # barras invertidas no fim da senha precisam ser dobradas dentro das aspas
        $s = $Senha -replace '(\\+)$', '$1$1'
        $r = Invoke-Nativo -Exe $exe -Argumentos ('--creds "{0}" "{1}"' -f $Usuario, $s) -TimeoutSeg 60
        Escrever-Log ("sunshine --creds -> codigo {0} (expirou: {1})" -f $r.Codigo, $r.Expirou) -SoLog
        if ($null -ne $rootAntigo) {
            $volt = Restore-RootEstadoSunshine -Arquivo $ArquivoEstado -RootAntigo $rootAntigo
            Escrever-Log ("sunshine_state.json: root (identidade/pareamentos) devolvido: {0}" -f $volt) -SoLog
        }
        return ((-not $r.Expirou) -and $r.Codigo -eq 0)
    } finally {
        if ($estavaRodando -or $svc) { Start-Service SunshineService -ErrorAction SilentlyContinue }
    }
}

# Confere usuario/senha no painel local (https://127.0.0.1:47990/api/pin): $true se aceitos (sem HTTP 401).
function Test-SenhaLocal {
    param([string]$Usuario, [string]$Senha, [int]$EsperaSeg = 90)   # o servico pode levar ~30 s para voltar
    if (-not ('AcessoRemotoSslInst' -as [type])) {
        Add-Type -TypeDefinition @'
using System.Net;
public static class AcessoRemotoSslInst {
    public static void Ativar() {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
        ServicePointManager.ServerCertificateValidationCallback = delegate { return true; };
    }
}
'@
    }
    [AcessoRemotoSslInst]::Ativar()
    $hdr = @{ Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${Usuario}:${Senha}")) }
    $fim = (Get-Date).AddSeconds($EsperaSeg)
    while ((Get-Date) -lt $fim) {
        try {
            $null = Invoke-RestMethod -Method Get -Uri ("https://127.0.0.1:{0}/api/pin" -f $Script:PortaPainel) -Headers $hdr -TimeoutSec 3
            return $true
        } catch {
            $cod = 0; try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
            if ($cod -eq 401) { return $false }
            if ($cod -ne 0) { return $true }   # outro HTTP: o painel respondeu e a senha nao foi recusada
            Wait-Ui 1000
        }
    }
    return $null   # nao deu para verificar
}

function Get-ProblemCode {
    param([string]$InstanceId)
    try {
        $p = Get-PnpDeviceProperty -InstanceId $InstanceId -KeyName 'DEVPKEY_Device_ProblemCode' -ErrorAction Stop
        return [int]$p.Data
    } catch { return $null }
}

function Get-TailscaleStatusJson {
    if (-not (Test-Path $Script:TailscaleExe)) { return $null }
    $r = Invoke-Nativo -Exe $Script:TailscaleExe -Argumentos 'status --json' -TimeoutSeg 20
    try { return (($r.Saida -join "`n") | ConvertFrom-Json) } catch { return $null }
}

function Test-WingetInstalado {
    param([string]$Id)
    $r = Invoke-Nativo -Exe 'winget' -Argumentos ("list --id {0} -e --accept-source-agreements" -f $Id) -TimeoutSeg 120
    return ((-not $r.Expirou) -and $r.Codigo -eq 0)
}

# ------------------------------------------------------------------ janela do instalador
function New-JanelaInstalador {
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $f = New-Object System.Windows.Forms.Form
    $f.Text = (T 'i.janela_titulo')
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedSingle'; $f.MaximizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(620, 430); $f.Font = New-Object Drawing.Font('Segoe UI', 10)
    $f.BackColor = [Drawing.Color]::FromArgb(246, 248, 250)

    $topo = New-Object System.Windows.Forms.Panel; $topo.SetBounds(0, 0, 620, 70); $topo.BackColor = $Script:Azul
    $t1 = New-Object System.Windows.Forms.Label; $t1.Text = (T 'i.banner_titulo'); $t1.ForeColor = 'White'
    $t1.Font = New-Object Drawing.Font('Segoe UI Semibold', 17); $t1.SetBounds(20, 8, 580, 34)
    $t2 = New-Object System.Windows.Forms.Label; $t2.Text = ((T 'i.banner_sub') + '   v' + $Script:Versao); $t2.ForeColor = [Drawing.Color]::FromArgb(220, 232, 255)
    $t2.SetBounds(22, 42, 580, 22)
    $topo.Controls.AddRange(@($t1, $t2))
    $f.Controls.Add($topo)

    $novoPainel = { $p = New-Object System.Windows.Forms.Panel; $p.SetBounds(0, 70, 620, 360); $p.Visible = $false; $p }

    # --- opcoes
    $pOp = & $novoPainel
    $lIntro = New-Object System.Windows.Forms.Label; $lIntro.Text = (T 'i.op_intro'); $lIntro.SetBounds(24, 18, 572, 76)
    $lNeed = New-Object System.Windows.Forms.Label; $lNeed.Text = (T 'i.op_precisa'); $lNeed.SetBounds(24, 98, 572, 70)
    $gb = New-Object System.Windows.Forms.GroupBox; $gb.Text = (T 'i.op_avancado'); $gb.SetBounds(24, 176, 572, 118)
    $chk = New-Object System.Windows.Forms.CheckBox; $chk.Text = (T 'i.op_vdd'); $chk.Checked = $false; $chk.SetBounds(14, 26, 546, 44)
    $lAv = New-Object System.Windows.Forms.Label; $lAv.Text = (T 'i.op_vdd_aviso'); $lAv.ForeColor = $Script:Ambar; $lAv.Font = New-Object Drawing.Font('Segoe UI', 9); $lAv.SetBounds(32, 72, 530, 40)
    $gb.Controls.AddRange(@($chk, $lAv))
    $btInst = New-Object System.Windows.Forms.Button; $btInst.Text = (T 'i.op_instalar'); $btInst.SetBounds(380, 308, 120, 36)
    $btInst.FlatStyle = 'Flat'; $btInst.BackColor = $Script:Azul; $btInst.ForeColor = 'White'; $btInst.FlatAppearance.BorderSize = 0
    $btCan = New-Object System.Windows.Forms.Button; $btCan.Text = (T 'g.cancelar'); $btCan.SetBounds(508, 308, 88, 36)
    $pOp.Controls.AddRange(@($lIntro, $lNeed, $gb, $btInst, $btCan))

    # --- progresso
    $pPr = & $novoPainel
    $fonteSim = New-Object Drawing.Font('Segoe UI Symbol', 12)
    $nomes = @((T 'i.etapa1'), (T 'i.etapa2'), (T 'i.etapa3'), (T 'i.etapa4'), (T 'i.etapa5'), (T 'i.etapa6'), (T 'i.etapa7'), (T 'i.etapa8'))
    $icones = @(); $rotulos = @()
    for ($i = 0; $i -lt 8; $i++) {
        $li = New-Object System.Windows.Forms.Label; $li.Font = $fonteSim; $li.Text = [string][char]0x00B7; $li.ForeColor = [Drawing.Color]::Gray
        $li.SetBounds(24, 8 + $i * 27, 30, 25); $li.TextAlign = 'MiddleCenter'
        $lt = New-Object System.Windows.Forms.Label; $lt.Text = $nomes[$i]; $lt.ForeColor = [Drawing.Color]::Gray
        $lt.SetBounds(60, 8 + $i * 27, 536, 25); $lt.TextAlign = 'MiddleLeft'
        $pPr.Controls.AddRange(@($li, $lt)); $icones += $li; $rotulos += $lt
    }
    $barra = New-Object System.Windows.Forms.ProgressBar; $barra.SetBounds(24, 230, 572, 18); $barra.Minimum = 0; $barra.Maximum = 100
    $stat = New-Object System.Windows.Forms.Label; $stat.SetBounds(24, 256, 572, 40); $stat.ForeColor = [Drawing.Color]::FromArgb(40, 40, 40)
    $link = New-Object System.Windows.Forms.LinkLabel; $link.SetBounds(24, 298, 440, 24); $link.Visible = $false
    $btPular = New-Object System.Windows.Forms.Button; $btPular.Text = (T 'i.pular_login'); $btPular.SetBounds(476, 294, 120, 30); $btPular.Visible = $false
    $lDet = New-Object System.Windows.Forms.LinkLabel; $lDet.Text = ((T 'i.det_mostrar') + ' ' + [char]0x25BE); $lDet.SetBounds(24, 330, 300, 22)
    $det = New-Object System.Windows.Forms.TextBox; $det.Multiline = $true; $det.ReadOnly = $true; $det.ScrollBars = 'Vertical'
    $det.SetBounds(24, 356, 572, 150); $det.Visible = $false; $det.BackColor = 'White'; $det.Font = New-Object Drawing.Font('Consolas', 9)
    $pPr.Controls.AddRange(@($barra, $stat, $link, $btPular, $lDet, $det))

    # --- final
    $pFi = & $novoPainel
    $fTit = New-Object System.Windows.Forms.Label; $fTit.SetBounds(24, 14, 572, 34); $fTit.Font = New-Object Drawing.Font('Segoe UI Semibold', 15)
    $fLab = New-Object System.Windows.Forms.Label; $fLab.Text = (T 'i.fim_este_pc'); $fLab.SetBounds(24, 58, 572, 22); $fLab.ForeColor = [Drawing.Color]::Gray
    $fNome = New-Object System.Windows.Forms.Label; $fNome.SetBounds(24, 82, 420, 34); $fNome.Font = New-Object Drawing.Font('Segoe UI Semibold', 13); $fNome.TextAlign = 'MiddleLeft'
    $btCop = New-Object System.Windows.Forms.Button; $btCop.Text = (T 'g.copiar'); $btCop.SetBounds(456, 82, 140, 34)
    $fIns = New-Object System.Windows.Forms.Label; $fIns.SetBounds(24, 128, 572, 76)
    $fPro = New-Object System.Windows.Forms.Label; $fPro.SetBounds(24, 206, 572, 96); $fPro.Font = New-Object Drawing.Font('Segoe UI', 9)
    $btCon = New-Object System.Windows.Forms.Button; $btCon.Text = (T 'i.fim_abrir_conectar'); $btCon.SetBounds(24, 312, 230, 36)
    $btCon.FlatStyle = 'Flat'; $btCon.BackColor = $Script:Azul; $btCon.ForeColor = 'White'; $btCon.FlatAppearance.BorderSize = 0
    $lLog = New-Object System.Windows.Forms.LinkLabel; $lLog.Text = (T 'i.fim_abrir_log'); $lLog.SetBounds(270, 320, 190, 22)
    $btFim = New-Object System.Windows.Forms.Button; $btFim.Text = (T 'g.fechar'); $btFim.SetBounds(480, 312, 116, 36)
    $pFi.Controls.AddRange(@($fTit, $fLab, $fNome, $btCop, $fIns, $fPro, $btCon, $lLog, $btFim))

    $f.Controls.AddRange(@($pOp, $pPr, $pFi))
    $Script:UI = @{
        Form = $f; PnlOp = $pOp; PnlProg = $pPr; PnlFim = $pFi; ChkVdd = $chk; BtInstalar = $btInst; BtCancelar = $btCan
        Icones = $icones; Rotulos = $rotulos; Barra = $barra; Status = $stat; LinkLogin = $link; BtPular = $btPular
        LinkDet = $lDet; Detalhes = $det; FimTitulo = $fTit; FimNome = $fNome; BtCopiar = $btCop; FimInstr = $fIns
        FimProblemas = $fPro; BtConectar = $btCon; LinkLog = $lLog; BtFechar = $btFim; Expandido = $false; TextoCopia = ''
    }

    $btInst.Add_Click({ $Script:Escolheu = $true })
    $btCan.Add_Click({ $Script:Cancelou = $true; $Script:UI.Form.Close() })
    $btPular.Add_Click({ $Script:PularLogin = $true })
    $btFim.Add_Click({ $Script:UI.Form.Close() })
    $link.Add_LinkClicked({ try { Start-Process $Script:UI.LinkLogin.Text } catch { } })
    $lDet.Add_LinkClicked({ Switch-Detalhes })
    $lLog.Add_LinkClicked({ try { Start-Process notepad.exe -ArgumentList ('"' + $Script:ArqLog + '"') } catch { } })
    $btCop.Add_Click({
        $txt = $Script:UI.TextoCopia
        if ($txt) {
            try { [System.Windows.Forms.Clipboard]::SetText($txt) } catch { try { $txt | & "$env:SystemRoot\System32\clip.exe" } catch { } }
            $Script:UI.BtCopiar.Text = (T 'g.copiado')
        }
    })
    $btCon.Add_Click({ Start-Conectar })
    $f.Add_FormClosing({ if (-not $Script:Escolheu) { $Script:Cancelou = $true } })
    return $f
}

function Show-Painel {
    param([string]$Nome)
    $u = $Script:UI
    $u.PnlOp.Visible = ($Nome -eq 'opcoes'); $u.PnlProg.Visible = ($Nome -eq 'progresso'); $u.PnlFim.Visible = ($Nome -eq 'final')
    [System.Windows.Forms.Application]::DoEvents()
}

function Switch-Detalhes {
    param([switch]$Forcar)
    $u = $Script:UI
    $u.Expandido = (-not $u.Expandido) -or $Forcar
    $u.Detalhes.Visible = $u.Expandido
    $delta = 176
    $h = if ($u.Expandido) { 430 + $delta } else { 430 }
    $u.Form.ClientSize = New-Object Drawing.Size(620, $h)
    $u.PnlProg.Height = $h - 70
    $u.LinkDet.Text = $(if ($u.Expandido) { (T 'i.det_ocultar') + ' ' + [char]0x25B4 } else { (T 'i.det_mostrar') + ' ' + [char]0x25BE })
    [System.Windows.Forms.Application]::DoEvents()
}

# estado: pendente | andando | ok | aviso | falha
function Set-IconeEtapa {
    param([int]$N, [string]$Estado)
    $u = $Script:UI
    if (-not $u -or $N -lt 1 -or $N -gt $u.Icones.Count) { return }
    $ic = $u.Icones[$N - 1]; $rt = $u.Rotulos[$N - 1]
    switch ($Estado) {
        'andando' { $ic.Text = [string][char]0x23F3; $ic.ForeColor = $Script:Azul; $rt.ForeColor = [Drawing.Color]::Black; $rt.Font = New-Object Drawing.Font('Segoe UI Semibold', 10) }
        'ok'      { $ic.Text = [string][char]0x2713; $ic.ForeColor = $Script:Verde; $rt.ForeColor = [Drawing.Color]::Black; $rt.Font = New-Object Drawing.Font('Segoe UI', 10) }
        'aviso'   { $ic.Text = [string][char]0x26A0; $ic.ForeColor = $Script:Ambar; $rt.ForeColor = [Drawing.Color]::Black; $rt.Font = New-Object Drawing.Font('Segoe UI', 10) }
        'falha'   { $ic.Text = [string][char]0x2717; $ic.ForeColor = $Script:Vermelho; $rt.ForeColor = [Drawing.Color]::Black; $rt.Font = New-Object Drawing.Font('Segoe UI', 10) }
        default   { $ic.Text = [string][char]0x00B7; $ic.ForeColor = [Drawing.Color]::Gray; $rt.ForeColor = [Drawing.Color]::Gray }
    }
    [System.Windows.Forms.Application]::DoEvents()
}

function Show-LinkLogin {
    param([string]$Url)
    if ($Script:UI) {
        $Script:UI.LinkLogin.Text = $Url; $Script:UI.LinkLogin.Visible = $true; $Script:UI.BtPular.Visible = $true
        [System.Windows.Forms.Application]::DoEvents()
    } else {
        Write-Host ''
        Write-Host ('    >>> ' + (T 'i.login_console')) -ForegroundColor Yellow
        Write-Host "    $Url" -ForegroundColor White
        Write-Host ''
    }
}
function Hide-LinkLogin {
    if ($Script:UI) { $Script:UI.LinkLogin.Visible = $false; $Script:UI.BtPular.Visible = $false; [System.Windows.Forms.Application]::DoEvents() }
}

# Preenche a tela final. Nome/Ip podem ser vazios (Tailscale nao conectado).
function Show-Final {
    param([string]$Nome, [string]$Ip, [string[]]$Falhas = @(), [string[]]$Avisos = @(), [bool]$SenhaOk = $true)
    $u = $Script:UI
    if ($Falhas.Count -eq 0) { $u.FimTitulo.Text = (T 'i.fim_ok'); $u.FimTitulo.ForeColor = $Script:Verde }
    else { $u.FimTitulo.Text = (T 'i.fim_problemas'); $u.FimTitulo.ForeColor = $Script:Vermelho }
    if ($Ip) {
        $u.FimNome.Text = ('{0}   {1}   {2}' -f $Nome, [char]0x2014, $Ip)
        $u.TextoCopia = ('{0} ({1})' -f $Nome, $Ip)
        $u.BtCopiar.Enabled = $true
        $ins = (T 'i.fim_instr' $Nome)
        if (-not $SenhaOk) { $ins += "`n" + (T 'i.fim_sem_senha') }
        $u.FimInstr.Text = $ins
    } else {
        $u.FimNome.Text = (T 'i.fim_sem_ts_titulo'); $u.TextoCopia = ''; $u.BtCopiar.Enabled = $false
        $u.FimInstr.Text = (T 'i.fim_sem_ts')
    }
    $linhas = @()
    foreach ($x in $Falhas) { $linhas += ([string][char]0x2717 + ' ' + $x) }
    foreach ($x in $Avisos) { $linhas += ([string][char]0x26A0 + ' ' + $x) }
    $u.FimProblemas.Text = ($linhas -join "`n")
    $u.FimProblemas.ForeColor = $(if ($Falhas.Count -gt 0) { $Script:Vermelho } else { $Script:Ambar })
    $u.BtConectar.Enabled = [bool](Get-AtalhoConectar)
    $u.Barra.Value = 100
    $u.Form.ControlBox = $true
    if ($u.Expandido) { Switch-Detalhes }
    Show-Painel 'final'
}

function Get-AtalhoConectar {
    foreach ($n in (Get-TextoTodosIdiomas 'i.atalho_nome')) {
        $p = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) ($n + '.lnk')
        if (Test-Path $p) { return $p }
    }
    return $null
}

# Abre o Conectar SEM privilegios de administrador (via explorer.exe), como se fosse um clique no atalho.
function Start-Conectar {
    try {
        $lnk = Get-AtalhoConectar
        if ($lnk) { Start-Process -FilePath "$env:SystemRoot\explorer.exe" -ArgumentList ('"' + $lnk + '"') }
        else { Start-Process -FilePath "$env:SystemRoot\System32\wscript.exe" -ArgumentList ('"' + (Join-Path $Script:DestinoApp 'conectar.vbs') + '"') }
    } catch { }
}

# Janelinha "aplicando a senha" (barra continua) usada no -SoSenha.
function New-FormAplicando {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = (T 's.titulo'); $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.ControlBox = $false
    $f.ClientSize = New-Object Drawing.Size(440, 110); $f.Font = New-Object Drawing.Font('Segoe UI', 10); $f.TopMost = $true
    $l = New-Object System.Windows.Forms.Label; $l.Text = (T 's.aplicando'); $l.SetBounds(16, 14, 408, 48)
    $b = New-Object System.Windows.Forms.ProgressBar; $b.Style = 'Marquee'; $b.SetBounds(16, 70, 408, 18)
    $f.Controls.AddRange(@($l, $b))
    return $f
}

# ------------------------------------------------------------------ demonstracao (dados ficticios)
function Invoke-Demo {
    param([string]$Tela, [string]$Png)
    $Script:SemArquivoLog = $true
    $Script:Versao = Get-VersaoApp
    $f = $null
    switch ($Tela) {
        'senha' {
            $j = New-FormSenha -TemCredenciais $false
            $j.T1.Text = 'exemplo123'; $j.T2.Text = 'exemplo123'
            $f = $j.Form
        }
        default {
            $f = New-JanelaInstalador
            switch ($Tela) {
                'opcoes' { Show-Painel 'opcoes' }
                'progresso' {
                    $Script:ModoJanela = $true
                    $Script:UI.Form.Show(); Show-Painel 'progresso'
                    Etapa 1 8 (T 'i.etapa1')
                    Ok (T 'i.prog_ja' 'Sunshine (host)'); Ok (T 'i.prog_instalado' 'Moonlight (cliente)'); Ok (T 'i.prog_instalado' 'Tailscale (rede privada)')
                    Etapa 2 8 (T 'i.etapa2')
                    Ok (T 'i.svc_ok'); Ok (T 'i.fw_ja'); Ok (T 'i.fw_ts_ja')
                    Etapa 3 8 (T 'i.etapa3')
                    Info (T 'i.gpu_detectada' 'NVIDIA GeForce RTX 3060' 'NVIDIA')
                    Ok (T 'i.conf_chaves' 'encoder, nvenc_preset, nvenc_twopass, origin_web_ui_allowed')
                    Ok (T 'i.painel_regra_criada')
                    Etapa 4 8 (T 'i.etapa4')
                    Info (T 'i.vdd_pulado')
                    Etapa 5 8 (T 'i.etapa5')
                    Info (T 'i.ts_aguardando')
                    Show-LinkLogin 'https://login.tailscale.com/a/1a2b3c4d5e6f'
                    Set-StatusUi (T 'i.status_aguardando_login')
                    $Script:UI.Barra.Value = 57
                    Switch-Detalhes -Forcar
                    $Script:UI.Detalhes.SelectionStart = $Script:UI.Detalhes.Text.Length; $Script:UI.Detalhes.ScrollToCaret()
                }
                'final' {
                    Show-Final -Nome 'escritorio' -Ip '100.101.102.103' -Falhas @() -Avisos @() -SenhaOk $true
                    $Script:UI.BtConectar.Enabled = $true   # no demo nao ha atalho real
                }
                default { throw "Tela de demonstracao desconhecida: $Tela" }
            }
            $f = $Script:UI.Form
        }
    }
    if ($Png) { Save-FormPng -Form $f -Caminho $Png; Get-TextosForm $f | ForEach-Object { Write-Output ("TXT: " + $_) }; $f.Dispose(); Write-Output "OK: $Png" }
    else { $f.TopMost = $true; [void]$f.ShowDialog() }
}

if ($SomenteFuncoes) { return }
if ($Demo) { Invoke-Demo -Tela $Demo -Png $Captura; return }

# ----------------------------------------------------------------- execucao
$Script:ModoJanela = (-not $SemJanela)

function Show-ErroFatal {
    param([string]$Msg)
    try { Escrever-Log ("ERRO FATAL: " + $Msg) -SoLog } catch { }
    if ($Script:ModoJanela) {
        try { [void][System.Windows.Forms.MessageBox]::Show($Msg, (T 'i.janela_titulo'), 'OK', 'Error') } catch { }
    } else { Write-Host $Msg -ForegroundColor Red }
}

if (-not (Test-Admin)) {
    Show-ErroFatal (T 'i.precisa_admin')
    exit 1
}

# ---- modo -SoSenha: so troca a senha de acesso ----
if ($SoSenha) {
    try {
        if (-not (Test-Path (Join-Path $Script:SunshineDir 'sunshine.exe'))) { throw (T 'i.sunshine_exe_ausente') }
        $senha = if ($SenhaAcesso) { $SenhaAcesso } elseif ($Script:ModoJanela) { Show-SenhaAcesso -TemCredenciais ([bool](Get-UsuarioSunshine)) }
                 else { $x = Read-Host (T 's.titulo'); $x }
        if (-not $senha) { exit 0 }
        $msg = Test-SenhaAcessoValida -Senha $senha
        if ($msg) { throw $msg }
        $janelaAp = $null
        if ($Script:ModoJanela) { $janelaAp = New-FormAplicando; $janelaAp.Show(); [System.Windows.Forms.Application]::DoEvents() }
        try {
            $okCred = Set-CredenciaisSunshine -Usuario $Script:UsuarioAcesso -Senha $senha
            $veri = if ($okCred) { Test-SenhaLocal -Usuario $Script:UsuarioAcesso -Senha $senha } else { $false }
        } finally { if ($janelaAp) { $janelaAp.Close(); $janelaAp.Dispose() } }
        if (-not $okCred) { throw (T 'i.senha_nao_aplicou') }
        if ($veri -eq $false) { throw (T 'i.senha_recusada') }
        $texto = if ($veri) { T 's.trocada_ok' } else { T 's.trocada_nao_conferiu' }
        if ($Script:ModoJanela) { [void][System.Windows.Forms.MessageBox]::Show($texto, (T 's.titulo'), 'OK', 'Information') } else { Write-Host $texto -ForegroundColor Green }
        exit 0
    } catch {
        Show-ErroFatal $_.Exception.Message
        exit 1
    }
}

try {

# ---- janela: opcoes ----
if ($Script:ModoJanela) {
    $janela = New-JanelaInstalador
    $janela.TopMost = $true
    $janela.Show()
    $janela.Activate()
    $janela.TopMost = $false
    $Script:UI.Form.ControlBox = $true
    if (-not ($MonitorVirtual -or $SemMonitorVirtual)) {
        Show-Painel 'opcoes'
        while (-not $Script:Escolheu -and -not $Script:Cancelou) { Wait-Ui 100 }
        if ($Script:Cancelou) { exit 0 }
        $querVdd = [bool]$Script:UI.ChkVdd.Checked
    } else { $Script:Escolheu = $true; $querVdd = [bool]$MonitorVirtual }
    Show-Painel 'progresso'
    $Script:UI.Form.ControlBox = $false
    foreach ($i in 1..8) { Set-IconeEtapa $i 'pendente' }
} else {
    $querVdd = $false
    if ($MonitorVirtual) { $querVdd = $true }
    elseif (-not $SemMonitorVirtual) {
        Write-Host ('    ' + (T 'i.vdd_pergunta_console') + ' ') -ForegroundColor Gray -NoNewline
        try { $r = Read-Host } catch { $r = 'N' }
        $querVdd = ($r -match '^\s*[sSyY]')
    }
    $Host.UI.RawUI.WindowTitle = (T 'i.janela_titulo')
}

Escrever-Log ("=== Acesso Remoto v{0}: {1} ===" -f $Script:Versao, (T 'i.titulo_log')) 'White'
Escrever-Log ("Log: {0}" -f $Script:ArqLog) 'DarkGray'

# ---- 1. Programas ----
Etapa 1 $Script:TotalEtapas (T 'i.etapa1')
$winget = Get-Command winget -ErrorAction SilentlyContinue
if (-not $winget) {
    Falha (T 'i.sem_winget')
} else {
    $programas = @(
        @{ Id = 'LizardByte.Sunshine';                           Nome = 'Sunshine (host)' },
        @{ Id = 'MoonlightGameStreamingProject.Moonlight';       Nome = 'Moonlight (cliente)' },
        @{ Id = 'Tailscale.Tailscale';                           Nome = 'Tailscale (rede privada)' }
    )
    foreach ($pg in $programas) {
        try {
            Set-StatusUi (T 'i.status_instalando' $pg.Nome)
            if (Test-WingetInstalado $pg.Id) { Ok (T 'i.prog_ja' $pg.Nome); continue }
            Info (T 'i.prog_instalando' $pg.Nome)
            $r = Invoke-Nativo -Exe 'winget' -Argumentos ("install --id {0} -e --silent --accept-package-agreements --accept-source-agreements" -f $pg.Id) -Visivel -TimeoutSeg 1800
            Escrever-Log ("winget {0} -> codigo {1}" -f $pg.Id, $r.Codigo) -SoLog
            if (Test-WingetInstalado $pg.Id) { Ok (T 'i.prog_instalado' $pg.Nome) }
            else { Falha (T 'i.prog_falhou' $pg.Nome $r.Codigo) }
        } catch { Falha ("{0}: {1}" -f $pg.Nome, $_.Exception.Message) }
    }
}

# ---- 2. Servico e firewall do Sunshine ----
Etapa 2 $Script:TotalEtapas (T 'i.etapa2')
try {
    if (-not (Test-Path $Script:SunshineDir)) {
        Falha (T 'i.sunshine_pasta_ausente')
    } else {
        if (-not (Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue)) {
            Info (T 'i.svc_registrando')
            $bat = Join-Path $Script:SunshineDir 'scripts\install-service.bat'
            if (Test-Path $bat) {
                $null = Invoke-Nativo -Exe 'cmd.exe' -Argumentos ('/c ""' + $bat + '" < nul"') -TimeoutSeg 120
            } else { Falha (T 'i.svc_bat_ausente') }
        }
        if (Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue) {
            $null = & sc.exe config SunshineService start= auto
            $svc = Get-Service SunshineService
            if ($svc.Status -ne 'Running') { Start-Service SunshineService; Wait-Ui 2000 }
            if ((Get-Service SunshineService).Status -eq 'Running') { Ok (T 'i.svc_ok') }
            else { Falha (T 'i.svc_nao_iniciou') }
        } else { Falha (T 'i.svc_ausente') }

        $regra = Get-NetFirewallRule -DisplayName 'Sunshine' -ErrorAction SilentlyContinue
        if ($regra) { Ok (T 'i.fw_ja') }
        else {
            $fw = Join-Path $Script:SunshineDir 'scripts\add-firewall-rule.bat'
            if (Test-Path $fw) {
                $null = Invoke-Nativo -Exe 'cmd.exe' -Argumentos ('/c ""' + $fw + '" < nul"') -TimeoutSeg 120
                if (Get-NetFirewallRule -DisplayName 'Sunshine' -ErrorAction SilentlyContinue) { Ok (T 'i.fw_criada') }
                else { Aviso (T 'i.fw_nao_apareceu') }
            } else { Aviso (T 'i.fw_bat_ausente') }
        }

        # regras proprias para a faixa do Tailscale (a regra do Sunshine e por programa e nem sempre basta)
        $portaBase = Get-PortaBaseSunshine
        Escrever-Log ("Porta base do Sunshine: {0}" -f $portaBase) -SoLog
        $resRegras = @(Set-RegrasFirewallSunshine -PortaBase $portaBase)
        foreach ($rr in $resRegras) {
            switch ($rr.Resultado) {
                'ja'       { Ok (T 'i.fw_ts_ja') }
                'criada'   { Ok (T 'i.fw_ts_criada' $rr.Nome) }
                'recriada' { Ok (T 'i.fw_ts_recriada' $rr.Nome) }
                default    { Aviso (T 'i.fw_ts_falhou' $rr.Nome $rr.Erro) }
            }
            if ($rr.SoIPv4) { Info (T 'i.fw_ts_so_ipv4' $rr.Nome) }
        }
    }
} catch { Falha (T 'i.falha_etapa' 2 $_.Exception.Message) }

# ---- 3. Configuracao do encoder + painel so via Tailscale ----
Etapa 3 $Script:TotalEtapas (T 'i.etapa3')
$gpu = $null
try {
    $gpu = Get-GpuReal
    Info (T 'i.gpu_detectada' $gpu.Nome $gpu.Fabricante)
    $chaves = Get-SunshineChaves -Fabricante $gpu.Fabricante
    if ($chaves.Count -eq 0) { Aviso (T 'i.gpu_desconhecida') }
    $chaves['origin_web_ui_allowed'] = 'wan'
    if (Test-Path $Script:SunshineDir) {
        $add = @(Merge-SunshineConf -Caminho $Script:SunshineConf -Chaves $chaves)
        if ($add.Count -gt 0) {
            Ok (T 'i.conf_chaves' ($add -join ', '))
            if (Get-Service SunshineService -ErrorAction SilentlyContinue) { Restart-Service SunshineService -Force; Wait-Ui 2000; Info (T 'i.svc_reiniciado') }
        } else { Ok (T 'i.conf_nada') }
    }
    if (Get-NetFirewallRule -DisplayName $Script:NomeRegraPainel -ErrorAction SilentlyContinue) {
        Ok (T 'i.painel_regra_ja')
    } else {
        $v4 = @('0.0.0.0-100.63.255.255', '100.128.0.0-255.255.255.255')
        $v6 = @('::-fd7a:115c:a1df:ffff:ffff:ffff:ffff:ffff', 'fd7a:115c:a1e1::-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff')
        $criada = $false
        try {
            New-NetFirewallRule -DisplayName $Script:NomeRegraPainel -Direction Inbound -Action Block -Protocol TCP -LocalPort 47990 -RemoteAddress ($v4 + $v6) -Profile Any -Description 'Bloqueia o painel do Sunshine (47990) para tudo que nao for Tailscale (100.64.0.0/10) ou localhost.' | Out-Null
            $criada = $true
        } catch {
            Escrever-Log ("Regra com IPv6 falhou ({0}); tentando so IPv4." -f $_.Exception.Message) -SoLog
            New-NetFirewallRule -DisplayName $Script:NomeRegraPainel -Direction Inbound -Action Block -Protocol TCP -LocalPort 47990 -RemoteAddress $v4 -Profile Any | Out-Null
            $criada = $true
        }
        if ($criada) { Ok (T 'i.painel_regra_criada') }
    }
} catch { Falha (T 'i.falha_etapa' 3 $_.Exception.Message) }

# ---- 4. Monitor virtual (opcional, avancado) ----
Etapa 4 $Script:TotalEtapas (T 'i.etapa4')
try {
    if (Test-VddInstalado -Dispositivos @(Get-PnpDevice -ErrorAction SilentlyContinue)) {
        Ok (T 'i.vdd_ja')
    } else {
        if (-not $querVdd) { Info (T 'i.vdd_pulado') }
        else {
            $arq = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'ARM64' } else { 'x86' }
            $busca = {
                $pastas = @()
                $pastas += Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages') -Directory -Filter 'VirtualDrivers.Virtual-Display-Driver_*' -ErrorAction SilentlyContinue
                $pastas += Get-ChildItem -Path 'C:\Users\*\AppData\Local\Microsoft\WinGet\Packages' -Directory -Filter 'VirtualDrivers.Virtual-Display-Driver_*' -ErrorAction SilentlyContinue
                $pastas | Select-Object -First 1
            }
            $pkg = & $busca
            if (-not $pkg) {
                Info (T 'i.vdd_baixando')
                $null = Invoke-Nativo -Exe 'winget' -Argumentos 'install --id VirtualDrivers.Virtual-Display-Driver -e --silent --accept-package-agreements --accept-source-agreements' -Visivel -TimeoutSeg 900
                $pkg = & $busca
            }
            if (-not $pkg) { throw (T 'i.vdd_pacote_ausente') }
            $achados = Find-ArquivosVdd -Pasta $pkg.FullName -Arq $arq
            $devcon = $achados.Devcon; $inf = $achados.Inf
            Escrever-Log ("monitor virtual: pacote {0}; devcon={1}; inf={2}" -f $pkg.FullName, $(if ($devcon) { $devcon.FullName } else { '-' }), $(if ($inf) { $inf.FullName } else { '-' })) -SoLog
            if (-not $devcon -or -not $inf) { Aviso (T 'i.vdd_devcon_ausente') }
            if ($devcon -and $inf) {
                $nomeGpu = if ($gpu -and $gpu.Nome) { $gpu.Nome } else { (Get-GpuReal).Nome }
                $pastaVdd = 'C:\VirtualDisplayDriver'
                New-Item -ItemType Directory -Path $pastaVdd -Force | Out-Null
                $gx = [Security.SecurityElement]::Escape([string]$nomeGpu)
                $xml = "<vdd_settings><monitors><count>1</count></monitors><gpu><friendlyname>$gx</friendlyname></gpu><global><g_refresh_rate>60</g_refresh_rate><g_refresh_rate>120</g_refresh_rate></global><resolutions><resolution><width>1920</width><height>1080</height><refresh_rate>60</refresh_rate></resolution><resolution><width>2560</width><height>1440</height><refresh_rate>60</refresh_rate></resolution></resolutions><options><CustomEdid>false</CustomEdid><PreventSpoof>false</PreventSpoof><EdidCeaOverride>false</EdidCeaOverride><HardwareCursor>true</HardwareCursor><SDR10bit>false</SDR10bit><HDRPlus>false</HDRPlus><logging>false</logging><debuglogging>false</debuglogging></options></vdd_settings>"
                [IO.File]::WriteAllText((Join-Path $pastaVdd 'vdd_settings.xml'), $xml, (New-Object Text.UTF8Encoding($false)))
                $reg = 'HKLM:\SOFTWARE\MikeTheTech\VirtualDisplayDriver'
                if (-not (Test-Path $reg)) { New-Item -Path $reg -Force | Out-Null }
                Set-ItemProperty -Path $reg -Name 'VDDPATH' -Value $pastaVdd

                Info (T 'i.vdd_instalando')
                $r = Invoke-Nativo -Exe $devcon.FullName -Argumentos ('install "' + $inf.FullName + '" Root\MttVDD') -TimeoutSeg 180
                Escrever-Log ("devcon -> {0}: {1}" -f $r.Codigo, ($r.Saida -join ' | ')) -SoLog
                Wait-Ui 5000

                # Protecao contra o erro 43 na GPU real apos instalar o driver virtual.
                $gpus = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | Where-Object {
                    $_.FriendlyName -notmatch 'Virtual|Basic|Parsec|MttVDD|Indirect' -and $_.InstanceId -notlike 'ROOT\*' })
                $ruins = @($gpus | Where-Object { $c = Get-ProblemCode $_.InstanceId; ($null -ne $c) -and ($c -ne 0) })
                foreach ($g in $ruins) {
                    Info (T 'i.vdd_gpu_erro' $g.FriendlyName (Get-ProblemCode $g.InstanceId))
                    $null = Invoke-Nativo -Exe 'pnputil.exe' -Argumentos ('/restart-device "' + $g.InstanceId + '"') -TimeoutSeg 60
                }
                if ($ruins.Count -gt 0) { Wait-Ui 5000 }
                $aindaRuins = @($gpus | Where-Object { $c = Get-ProblemCode $_.InstanceId; ($null -ne $c) -and ($c -ne 0) })
                if ($aindaRuins.Count -gt 0) {
                    $vdd = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' })
                    foreach ($d in $vdd) { $null = Invoke-Nativo -Exe 'pnputil.exe' -Argumentos ('/remove-device "' + $d.InstanceId + '"') -TimeoutSeg 60 }
                    Falha (T 'i.vdd_removido_protecao')
                } else {
                    if ($ruins.Count -gt 0) { Ok (T 'i.vdd_gpu_ok') }
                    if (@(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' }).Count -gt 0) { Ok (T 'i.vdd_instalado') }
                    else { Aviso (T 'i.vdd_nao_apareceu') }
                }
            }
        }
    }
} catch { Falha (T 'i.falha_etapa_vdd' $_.Exception.Message) }

# ---- 5. Tailscale ----
Etapa 5 $Script:TotalEtapas (T 'i.etapa5')
$tsNome = $null; $tsIp = $null
try {
    if (-not (Test-Path $Script:TailscaleExe)) { throw (T 'i.ts_exe_ausente') }
    $svcTs = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
    if ($svcTs -and $svcTs.Status -ne 'Running') { Start-Service Tailscale; Wait-Ui 3000 }
    $st = Get-TailscaleStatusJson
    if ($st -and $st.BackendState -eq 'Running') {
        $null = Invoke-Nativo -Exe $Script:TailscaleExe -Argumentos 'set --unattended' -TimeoutSeg 30
        Ok (T 'i.ts_ja_conectado')
    } else {
        $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
        $p = Start-Process -FilePath $Script:TailscaleExe -ArgumentList 'up --unattended' -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
        $null = $p.Handle
        $urlMostrada = $false
        $Script:PularLogin = $false
        $limite = (Get-Date).AddMinutes(10)
        Info (T 'i.ts_aguardando')
        Set-StatusUi (T 'i.status_aguardando_login')
        while (-not $p.HasExited -and (Get-Date) -lt $limite -and -not $Script:PularLogin) {
            Wait-Ui 700
            if (-not $urlMostrada) {
                $txt = ((Get-Content $o -ErrorAction SilentlyContinue) + (Get-Content $e -ErrorAction SilentlyContinue)) -join "`n"
                if ($txt -match '(https://login\.tailscale\.com/\S+|https://\S+/a/\S+)') {
                    $url = $Matches[1]
                    $urlMostrada = $true
                    Escrever-Log ("URL de login: $url") -SoLog
                    Show-LinkLogin $url
                    try { Start-Process $url } catch { }
                }
            }
        }
        Hide-LinkLogin
        if (-not $p.HasExited) {
            try { $p.Kill() } catch { }
            Aviso (T 'i.ts_login_incompleto')
        } else {
            $txtFim = ((Get-Content $o -ErrorAction SilentlyContinue) + (Get-Content $e -ErrorAction SilentlyContinue)) -join "`n"
            Escrever-Log ("tailscale up -> {0}: {1}" -f $p.ExitCode, $txtFim) -SoLog
            if ($p.ExitCode -ne 0 -and $txtFim -match 'requires mentioning|non-default') {
                $null = Invoke-Nativo -Exe $Script:TailscaleExe -Argumentos 'set --unattended' -TimeoutSeg 30
            }
        }
        Remove-Item $o, $e -Force -ErrorAction SilentlyContinue
    }
    $st = Get-TailscaleStatusJson
    if ($st -and $st.BackendState -eq 'Running') {
        $self = Get-SelfTailscale $st
        $r = Invoke-Nativo -Exe $Script:TailscaleExe -Argumentos 'ip -4' -TimeoutSeg 20
        $tsIp = ($r.Saida | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' } | Select-Object -First 1)
        if (-not $tsIp) { $tsIp = $self.IP }
        $tsNome = $self.Nome
        Ok (T 'i.ts_conectado' $tsNome $tsIp)
        if ($self.Dns) { Info (T 'i.ts_nome_completo' $self.Dns) }
    } else {
        Aviso (T 'i.ts_nao_conectado')
    }
} catch { Falha (T 'i.falha_etapa_ts' $_.Exception.Message) }

# ---- 6. Senha de acesso + origens do painel ----
Etapa 6 $Script:TotalEtapas (T 'i.etapa6')
$senhaDefinida = $false
try {
    if (-not (Test-Path $Script:SunshineDir)) {
        Falha (T 'i.senha_sem_sunshine')
    } else {
        $precisaReiniciar = $false
        # 6a. origens (CSRF) com o nome/IP deste PC no Tailscale
        $stCsrf = Get-TailscaleStatusJson
        if ($stCsrf -and $stCsrf.BackendState -eq 'Running') {
            $origens = @(Get-OrigensCsrf -Status $stCsrf -Porta $Script:PortaPainel)
            $novas = @(Merge-CsrfOrigens -Caminho $Script:SunshineConf -Origens $origens)
            if ($novas.Count -gt 0) { Ok (T 'i.origens_liberadas' ($novas -join ', ')); $precisaReiniciar = $true }
            else { Ok (T 'i.origens_ja') }
        } else {
            Aviso (T 'i.origens_sem_ts')
        }

        # 6b. senha de acesso (usuario fixo "acesso")
        $usuarioAtual = Get-UsuarioSunshine
        $senha = $SenhaAcesso
        if ($senha) {
            $msg = Test-SenhaAcessoValida -Senha $senha
            if ($msg) { Aviso (T 'i.senha_param_ignorada' $msg); $senha = '' }
        } else {
            Info (T 'i.senha_abrindo')
            Set-StatusUi (T 'i.status_senha')
            if ($Script:ModoJanela) { $senha = Show-SenhaAcesso -TemCredenciais ([bool]$usuarioAtual) }
            else { $senha = Show-SenhaAcesso -TemCredenciais ([bool]$usuarioAtual) }
        }
        if ($senha) {
            Set-StatusUi (T 'i.status_aplicando_senha')
            if (Set-CredenciaisSunshine -Usuario $Script:UsuarioAcesso -Senha $senha) {
                $precisaReiniciar = $false   # o servico ja foi reiniciado pela troca de credenciais
                $veri = Test-SenhaLocal -Usuario $Script:UsuarioAcesso -Senha $senha
                if ($veri -eq $false) { Falha (T 'i.senha_recusada') }
                else {
                    $senhaDefinida = $true
                    if ($veri) { Ok (T 'i.senha_definida_ok' $Script:UsuarioAcesso) }
                    else { Ok (T 'i.senha_definida_sem_conferir' $Script:UsuarioAcesso) }
                }
            } else { Falha (T 'i.senha_nao_aplicou') }
        } elseif ($usuarioAtual) {
            $senhaDefinida = ($usuarioAtual -eq $Script:UsuarioAcesso)
            if ($senhaDefinida) { Ok (T 'i.senha_mantida' $usuarioAtual) }
            else { Aviso (T 'i.senha_usuario_outro' $usuarioAtual $Script:UsuarioAcesso) }
        } else {
            Aviso (T 'i.senha_nenhuma')
        }
        if ($precisaReiniciar -and (Get-Service SunshineService -ErrorAction SilentlyContinue)) {
            Restart-Service SunshineService -Force; Wait-Ui 2000; Info (T 'i.svc_reiniciado')
        }
    }
} catch { Falha (T 'i.falha_etapa_senha' $_.Exception.Message) }

# ---- 7. Atalhos / app Conectar / desinstalador ----
Etapa 7 $Script:TotalEtapas (T 'i.etapa7')
try {
    $origem = $PSScriptRoot
    New-Item -ItemType Directory -Path $Script:DestinoApp -Force | Out-Null
    if ((Resolve-Path $origem).Path.TrimEnd('\') -ne (Resolve-Path $Script:DestinoApp).Path.TrimEnd('\')) {
        foreach ($f in @('conectar.ps1', 'conectar.vbs', 'Conectar.bat', 'conectar.ico', 'idioma.ps1', 'comum.ps1', 'versao.txt', 'instalar.ps1', 'desinstalar.ps1')) {
            $s = Join-Path $origem $f
            if (Test-Path $s) { Copy-Item -LiteralPath $s -Destination (Join-Path $Script:DestinoApp $f) -Force }
        }
    }
    $ps1 = Join-Path $Script:DestinoApp 'conectar.ps1'
    if (-not (Test-Path $ps1)) { throw (T 'i.conectar_ausente') }
    $vbs = Join-Path $Script:DestinoApp 'conectar.vbs'
    $ico = Join-Path $Script:DestinoApp 'conectar.ico'
    $moon = Get-ChildItem -Path $env:ProgramFiles -Filter 'Moonlight.exe' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
    $icone = if (Test-Path $ico) { $ico } elseif ($moon) { $moon.FullName } else { "$env:SystemRoot\System32\imageres.dll,109" }
    $ws = New-Object -ComObject WScript.Shell
    $nomeAtalho = (T 'i.atalho_nome') + '.lnk'
    $pastas = @([Environment]::GetFolderPath('CommonDesktopDirectory'), [Environment]::GetFolderPath('CommonPrograms'))
    # remove atalhos antigos de outro idioma (evita duplicar ao reinstalar)
    foreach ($pasta in $pastas) {
        foreach ($n in (Get-TextoTodosIdiomas 'i.atalho_nome')) {
            $velho = Join-Path $pasta ($n + '.lnk')
            if (($n + '.lnk') -ne $nomeAtalho -and (Test-Path $velho)) { Remove-Item $velho -Force -ErrorAction SilentlyContinue }
        }
    }
    foreach ($d in @($pastas | ForEach-Object { Join-Path $_ $nomeAtalho })) {
        $lnk = $ws.CreateShortcut($d)
        if (Test-Path $vbs) {
            # wscript roda o .vbs, que abre o PowerShell oculto (sem janela de terminal)
            $lnk.TargetPath = "$env:SystemRoot\System32\wscript.exe"
            $lnk.Arguments = '"' + $vbs + '"'
        } else {
            $lnk.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
            $lnk.Arguments = '-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ps1 + '"'
        }
        $lnk.WorkingDirectory = $Script:DestinoApp
        $lnk.IconLocation = $icone
        $lnk.Description = (T 'i.atalho_desc')
        $lnk.Save()
        Ok (T 'i.atalho_criado' $d)
    }
    # entrada em Configuracoes > Aplicativos
    try {
        Set-RegistroDesinstalacao -Caminho $Script:ChaveDesinstalar -Versao $Script:Versao -Pasta $Script:DestinoApp -Icone $(if ($moon) { $moon.FullName } else { '' })
        Ok (T 'i.registro_ok')
    } catch { Aviso (T 'i.registro_falhou' $_.Exception.Message) }
} catch { Falha (T 'i.falha_etapa' 7 $_.Exception.Message) }

# ---- 8. Verificacao final do Sunshine ----
Etapa 8 $Script:TotalEtapas (T 'i.etapa8')
try {
    if (-not (Test-Path (Join-Path $Script:SunshineDir 'sunshine.exe'))) {
        Info (T 'i.ver_sem_sunshine')
    } else {
        $pb = Get-PortaBaseSunshine
        $portasVer = @($pb, ($pb + 1))
        $txtPortas = ($portasVer -join ', ')
        Info (T 'i.ver_aguardando' $txtPortas)
        Set-StatusUi (T 'i.ver_aguardando' $txtPortas)
        $respondeu = Wait-PortasLocais -Portas $portasVer -EsperaSeg 60
        if (-not $respondeu) {
            Info (T 'i.ver_reiniciando')
            $svcV = Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue
            if ($svcV) {
                try {
                    if ($svcV.Status -eq 'Running') { Restart-Service SunshineService -Force } else { Start-Service SunshineService }
                } catch { Escrever-Log ("Iniciar SunshineService: " + $_.Exception.Message) -SoLog }
            }
            $respondeu = Wait-PortasLocais -Portas $portasVer -EsperaSeg 60
        }
        if ($respondeu) { Ok (T 'i.ver_ok' $txtPortas) }
        else {
            Falha (T 'i.ver_falhou' $txtPortas)
            $arqLogSun = Join-Path $Script:SunshineDir 'config\sunshine.log'
            $linhasLog = @(Get-LinhasLogSunshine -Arquivo $arqLogSun)
            if ($linhasLog.Count -gt 0) {
                Escrever-Log (T 'i.ver_log_cab' $arqLogSun) -SoLog
                foreach ($ll in $linhasLog) { Escrever-Log ("    | " + $ll) -SoLog }
            } else { Escrever-Log (T 'i.ver_sem_log' $arqLogSun) -SoLog }
        }
    }
    $seg = Get-SegurancaTerceiros
    Escrever-Log ("Firewalls de terceiros: [{0}]; antivirus de terceiros: [{1}]" -f ($seg.Firewalls -join '; '), ($seg.Antivirus -join '; ')) -SoLog
    if ($seg.Firewalls.Count -gt 0) { Aviso (T 'i.fw_terceiro' ($seg.Firewalls -join ', ')) }
} catch { Falha (T 'i.falha_etapa' 8 $_.Exception.Message) }

Fechar-EtapaAtual
Escrever-Log ("Fim. Falhas: {0}; avisos: {1}" -f $Script:Falhas.Count, $Script:Avisos.Count) -SoLog

# ---- resumo ----
if ($Script:ModoJanela) {
    $Script:UI.BtPular.Visible = $false
    Show-Final -Nome $tsNome -Ip $tsIp -Falhas @($Script:Falhas) -Avisos @($Script:Avisos) -SenhaOk $senhaDefinida
    while ($Script:UI.Form.Visible) { Wait-Ui 150 }
} else {
    Write-Host ''
    Write-Host '  ============================================================' -ForegroundColor Cyan
    if ($Script:Falhas.Count -eq 0) { Write-Host ('   ' + (T 'i.fim_ok')) -ForegroundColor Green }
    else {
        Write-Host ('   ' + (T 'i.fim_problemas')) -ForegroundColor Red
        foreach ($f in $Script:Falhas) { Write-Host "     - $f" -ForegroundColor Red }
    }
    foreach ($a in $Script:Avisos) { Write-Host ("     ({0}) {1}" -f (T 'g.aviso'), $a) -ForegroundColor Yellow }
    Write-Host ''
    if ($tsIp) {
        Write-Host ('   ' + (T 'i.fim_instr' $tsNome)) -ForegroundColor White
        if (-not $senhaDefinida) { Write-Host ('     ' + (T 'i.fim_sem_senha')) -ForegroundColor Yellow }
    } else {
        Write-Host ('   ' + (T 'i.fim_sem_ts')) -ForegroundColor Yellow
    }
    Write-Host '  ============================================================' -ForegroundColor Cyan
}
if ($Script:Falhas.Count -gt 0) { exit 1 }

} catch {
    Show-ErroFatal ((T 'i.erro_inesperado') + "`n`n" + $_.Exception.Message)
    exit 1
}
