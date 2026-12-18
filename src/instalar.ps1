#requires -Version 5.1
<#
  Acesso Remoto - instalador (host + cliente): Sunshine + Moonlight + Tailscale.
  Idempotente: pode ser executado quantas vezes quiser.
  Parametros:
    -MonitorVirtual      instala o monitor virtual sem perguntar
    -SemMonitorVirtual   pula o monitor virtual sem perguntar
    -SenhaAcesso <senha> define a "senha de acesso" (usuario fixo "acesso") sem perguntar (uso nao interativo)
    -SomenteFuncoes      so carrega as funcoes (usado nos testes)
#>
param(
    [switch]$MonitorVirtual,
    [switch]$SemMonitorVirtual,
    [string]$SenhaAcesso = '',
    [switch]$SomenteFuncoes
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Script:PastaDados   = Join-Path $env:ProgramData 'AcessoRemoto'
$Script:ArqLog       = Join-Path $Script:PastaDados 'instalar.log'
$Script:SunshineDir  = Join-Path $env:ProgramFiles 'Sunshine'
$Script:SunshineConf = Join-Path $Script:SunshineDir 'config\sunshine.conf'
$Script:TailscaleExe = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
$Script:DestinoApp   = Join-Path $env:ProgramFiles 'AcessoRemoto'
$Script:Versao       = '1.1.0'
$Script:UsuarioAcesso = 'acesso'
$Script:PortaPainel  = 47990
$Script:NomeRegraPainel ='AcessoRemoto - Painel Sunshine so via Tailscale'
$Script:Falhas  = New-Object System.Collections.ArrayList
$Script:Avisos  = New-Object System.Collections.ArrayList

# ---------------------------------------------------------------- utilitarios
function Escrever-Log {
    param([string]$Texto, [string]$Cor = 'Gray', [switch]$SoLog)
    $linha = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Texto
    try {
        if (-not (Test-Path $Script:PastaDados)) { New-Item -ItemType Directory -Path $Script:PastaDados -Force | Out-Null }
        Add-Content -LiteralPath $Script:ArqLog -Value $linha -Encoding UTF8
    } catch { }
    if (-not $SoLog) { Write-Host $Texto -ForegroundColor $Cor }
}

function Etapa {
    param([int]$N, [int]$Total, [string]$Titulo)
    Write-Host ''
    Escrever-Log ("[{0}/{1}] {2}" -f $N, $Total, $Titulo) 'Cyan'
}
function Ok    { param([string]$t) Escrever-Log ("    OK: $t") 'Green' }
function Info  { param([string]$t) Escrever-Log ("    $t") 'Gray' }
function Aviso { param([string]$t) Escrever-Log ("    AVISO: $t") 'Yellow'; [void]$Script:Avisos.Add($t) }
function Falha { param([string]$t) Escrever-Log ("    ERRO: $t") 'Red';    [void]$Script:Falhas.Add($t) }

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Executa um programa nativo. -Visivel mostra a saida ao vivo (winget); senao captura.
function Invoke-Nativo {
    param([string]$Exe, [string]$Argumentos = '', [int]$TimeoutSeg = 300, [switch]$Visivel)
    $res = [pscustomobject]@{ Codigo = -1; Saida = @(); Expirou = $false }
    if ($Visivel) {
        $p = Start-Process -FilePath $Exe -ArgumentList $Argumentos -NoNewWindow -PassThru
        $null = $p.Handle
        if (-not $p.WaitForExit($TimeoutSeg * 1000)) { try { $p.Kill() } catch { }; $res.Expirou = $true; return $res }
        $res.Codigo = $p.ExitCode
        return $res
    }
    $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
    try {
        $p = Start-Process -FilePath $Exe -ArgumentList $Argumentos -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
        $null = $p.Handle
        if (-not $p.WaitForExit($TimeoutSeg * 1000)) { try { $p.Kill() } catch { }; $res.Expirou = $true }
        else { $res.Codigo = $p.ExitCode }
        $res.Saida = @(Get-Content -LiteralPath $o -ErrorAction SilentlyContinue) + @(Get-Content -LiteralPath $e -ErrorAction SilentlyContinue)
    } finally { Remove-Item $o, $e -Force -ErrorAction SilentlyContinue }
    return $res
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

# Valida a senha de acesso: devolve '' se OK ou a mensagem de erro.
function Test-SenhaAcessoValida {
    param([string]$Senha, [string]$Confirmacao = $null)
    if ($Senha.Length -lt 6) { return 'A senha precisa ter pelo menos 6 caracteres.' }
    if ($Senha.Contains('"')) { return 'A senha nao pode ter aspas duplas (").' }
    if ($null -ne $Confirmacao -and $Senha -cne $Confirmacao) { return 'As duas senhas nao sao iguais.' }
    return ''
}

# Janela para escolher a senha de acesso. Retorna a senha, '' (deixou em branco/cancelou) ou $null nunca.
function Show-SenhaAcesso {
    param([bool]$TemCredenciais = $false)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Acesso Remoto - Senha de acesso deste PC'
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.TopMost = $true; $f.ClientSize = New-Object Drawing.Size(440, 270); $f.Font = New-Object Drawing.Font('Segoe UI', 10)
    $l = New-Object System.Windows.Forms.Label
    $txt = 'Escolha a SENHA DE ACESSO deste PC. Voce vai digita-la (uma unica vez) no "Conectar" dos outros PCs para entrar aqui.'
    if ($TemCredenciais) { $txt += "`nJa existe uma senha: deixe em branco e clique em Cancelar para mante-la." }
    $l.Text = $txt; $l.SetBounds(16, 12, 408, 70)
    $l1 = New-Object System.Windows.Forms.Label; $l1.Text = 'Senha (minimo 6)'; $l1.SetBounds(16, 92, 150, 22)
    $t1 = New-Object System.Windows.Forms.TextBox; $t1.UseSystemPasswordChar = $true; $t1.SetBounds(170, 89, 254, 26)
    $l2 = New-Object System.Windows.Forms.Label; $l2.Text = 'Repita a senha'; $l2.SetBounds(16, 126, 150, 22)
    $t2 = New-Object System.Windows.Forms.TextBox; $t2.UseSystemPasswordChar = $true; $t2.SetBounds(170, 123, 254, 26)
    $erro = New-Object System.Windows.Forms.Label; $erro.ForeColor = [Drawing.Color]::FromArgb(190, 30, 45); $erro.SetBounds(16, 160, 408, 44)
    $ok = New-Object System.Windows.Forms.Button; $ok.Text = 'Salvar'; $ok.SetBounds(232, 220, 90, 34)
    $ca = New-Object System.Windows.Forms.Button; $ca.Text = 'Cancelar'; $ca.SetBounds(334, 220, 90, 34); $ca.DialogResult = 'Cancel'
    $f.Controls.AddRange(@($l, $l1, $t1, $l2, $t2, $erro, $ok, $ca)); $f.AcceptButton = $ok; $f.CancelButton = $ca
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

# Aplica usuario+senha no Sunshine com "sunshine.exe --creds usuario senha" (servico parado durante a troca).
# Nunca registra a senha. Retorna $true se o comando terminou com codigo 0.
function Set-CredenciaisSunshine {
    param([string]$Usuario, [string]$Senha)
    $exe = Join-Path $Script:SunshineDir 'sunshine.exe'
    if (-not (Test-Path $exe)) { throw 'sunshine.exe nao encontrado.' }
    $svc = Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue
    $estavaRodando = ($svc -and $svc.Status -eq 'Running')
    if ($estavaRodando) { Stop-Service SunshineService -Force; Start-Sleep -Seconds 2 }
    try {
        # barras invertidas no fim da senha precisam ser dobradas dentro das aspas
        $s = $Senha -replace '(\\+)$', '$1$1'
        $r = Invoke-Nativo -Exe $exe -Argumentos ('--creds "{0}" "{1}"' -f $Usuario, $s) -TimeoutSeg 60
        Escrever-Log ("sunshine --creds -> codigo {0} (expirou: {1})" -f $r.Codigo, $r.Expirou) -SoLog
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
            $null = Invoke-RestMethod -Method Get -Uri ("https://127.0.0.1:{0}/api/pin" -f $Script:PortaPainel) -Headers $hdr -TimeoutSec 5
            return $true
        } catch {
            $cod = 0; try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
            if ($cod -eq 401) { return $false }
            if ($cod -ne 0) { return $true }   # outro HTTP: o painel respondeu e a senha nao foi recusada
            Start-Sleep -Seconds 1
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
    $null = & winget list --id $Id -e --accept-source-agreements
    return ($LASTEXITCODE -eq 0)
}

if ($SomenteFuncoes) { return }

# ----------------------------------------------------------------- execucao
if (-not (Test-Admin)) {
    Write-Host 'Este instalador precisa de administrador. Execute o Instalar.bat (ele pede a permissao).' -ForegroundColor Red
    exit 1
}
$TotalEtapas = 8
$Host.UI.RawUI.WindowTitle = 'Acesso Remoto - Instalador'
Write-Host ''
Escrever-Log ("=== Acesso Remoto v{0}: instalador (Sunshine + Moonlight + Tailscale) ===" -f $Script:Versao) 'White'
Escrever-Log ("Log: {0}" -f $Script:ArqLog) 'DarkGray'

# ---- 1. Programas ----
Etapa 1 $TotalEtapas 'Verificando o winget e instalando os programas'
$winget = Get-Command winget -ErrorAction SilentlyContinue
if (-not $winget) {
    Falha 'O winget nao foi encontrado. Instale o "Instalador de Aplicativo" pela Microsoft Store e rode de novo.'
} else {
    $programas = @(
        @{ Id = 'LizardByte.Sunshine';                           Nome = 'Sunshine (host)' },
        @{ Id = 'MoonlightGameStreamingProject.Moonlight';       Nome = 'Moonlight (cliente)' },
        @{ Id = 'Tailscale.Tailscale';                           Nome = 'Tailscale (rede privada)' }
    )
    foreach ($pg in $programas) {
        try {
            if (Test-WingetInstalado $pg.Id) { Ok ("{0} ja instalado." -f $pg.Nome); continue }
            Info ("Instalando {0}..." -f $pg.Nome)
            $r = Invoke-Nativo -Exe 'winget' -Argumentos ("install --id {0} -e --silent --accept-package-agreements --accept-source-agreements" -f $pg.Id) -Visivel -TimeoutSeg 1800
            Escrever-Log ("winget {0} -> codigo {1}" -f $pg.Id, $r.Codigo) -SoLog
            if (Test-WingetInstalado $pg.Id) { Ok ("{0} instalado." -f $pg.Nome) }
            else { Falha ("Nao consegui instalar {0} (codigo {1})." -f $pg.Nome, $r.Codigo) }
        } catch { Falha ("{0}: {1}" -f $pg.Nome, $_.Exception.Message) }
    }
}

# ---- 2. Servico e firewall do Sunshine ----
Etapa 2 $TotalEtapas 'Servico e firewall do Sunshine'
try {
    if (-not (Test-Path $Script:SunshineDir)) {
        Falha 'Pasta do Sunshine nao encontrada (C:\Program Files\Sunshine). Pulando esta etapa.'
    } else {
        if (-not (Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue)) {
            Info 'Servico nao registrado; registrando...'
            $bat = Join-Path $Script:SunshineDir 'scripts\install-service.bat'
            if (Test-Path $bat) {
                $null = Invoke-Nativo -Exe 'cmd.exe' -Argumentos ('/c ""' + $bat + '" < nul"') -TimeoutSeg 120
            } else { Falha 'scripts\install-service.bat nao existe.' }
        }
        if (Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue) {
            $null = & sc.exe config SunshineService start= auto
            $svc = Get-Service SunshineService
            if ($svc.Status -ne 'Running') { Start-Service SunshineService; Start-Sleep -Seconds 2 }
            if ((Get-Service SunshineService).Status -eq 'Running') { Ok 'SunshineService em execucao (inicio automatico).' }
            else { Falha 'SunshineService nao iniciou.' }
        } else { Falha 'SunshineService continua ausente.' }

        $regra = Get-NetFirewallRule -DisplayName 'Sunshine' -ErrorAction SilentlyContinue
        if ($regra) { Ok 'Regra de firewall do Sunshine ja existe.' }
        else {
            $fw = Join-Path $Script:SunshineDir 'scripts\add-firewall-rule.bat'
            if (Test-Path $fw) {
                $null = Invoke-Nativo -Exe 'cmd.exe' -Argumentos ('/c ""' + $fw + '" < nul"') -TimeoutSeg 120
                if (Get-NetFirewallRule -DisplayName 'Sunshine' -ErrorAction SilentlyContinue) { Ok 'Regra de firewall do Sunshine criada.' }
                else { Aviso 'Rodei add-firewall-rule.bat mas a regra "Sunshine" nao apareceu.' }
            } else { Aviso 'scripts\add-firewall-rule.bat nao existe.' }
        }
    }
} catch { Falha ("Etapa 2: " + $_.Exception.Message) }

# ---- 3. Configuracao do encoder + painel so via Tailscale ----
Etapa 3 $TotalEtapas 'Configurando o Sunshine para a sua placa de video'
$gpu = $null
try {
    $gpu = Get-GpuReal
    Info ("GPU detectada: {0} ({1})" -f $gpu.Nome, $gpu.Fabricante)
    $chaves = Get-SunshineChaves -Fabricante $gpu.Fabricante
    if ($chaves.Count -eq 0) { Aviso 'GPU nao reconhecida; deixando o encoder em automatico.' }
    $chaves['origin_web_ui_allowed'] = 'wan'
    if (Test-Path $Script:SunshineDir) {
        $add = @(Merge-SunshineConf -Caminho $Script:SunshineConf -Chaves $chaves)
        if ($add.Count -gt 0) {
            Ok ("Chaves adicionadas ao sunshine.conf: {0}" -f ($add -join ', '))
            if (Get-Service SunshineService -ErrorAction SilentlyContinue) { Restart-Service SunshineService -Force; Start-Sleep -Seconds 2; Info 'Servico do Sunshine reiniciado.' }
        } else { Ok 'sunshine.conf ja tinha todas as chaves (nada alterado).' }
    }
    if (Get-NetFirewallRule -DisplayName $Script:NomeRegraPainel -ErrorAction SilentlyContinue) {
        Ok 'Regra que limita o painel ao Tailscale ja existe.'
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
        if ($criada) { Ok 'Painel do Sunshine (porta 47990) agora so responde ao Tailscale e a este PC.' }
    }
} catch { Falha ("Etapa 3: " + $_.Exception.Message) }

# ---- 4. Monitor virtual ----
Etapa 4 $TotalEtapas 'Monitor virtual (opcional)'
try {
    $vddJa = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' })
    if ($vddJa.Count -gt 0) {
        Ok 'Monitor virtual ja instalado.'
    } else {
        $quer = $false
        if ($MonitorVirtual) { $quer = $true }
        elseif ($SemMonitorVirtual) { $quer = $false }
        else {
            try {
                Add-Type -AssemblyName System.Windows.Forms
                $dono = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false; WindowState = 'Minimized' }
                $dono.Show(); $dono.Hide()
                $resp = [System.Windows.Forms.MessageBox]::Show($dono,
                    "Instalar o monitor virtual?`n`nSó é necessário se você for acessar este PC com o monitor desligado ou sem monitor.`nSe o monitor fica sempre ligado, escolha Não.",
                    'Acesso Remoto - monitor virtual', 'YesNo', 'Question', 'Button2')
                $dono.Dispose()
                $quer = ($resp -eq 'Yes')
            } catch {
                Write-Host '    Instalar o monitor virtual (so para usar o PC com monitor desligado)? [S/N] ' -ForegroundColor Gray -NoNewline
                try { $r = Read-Host } catch { $r = 'N' }
                $quer = ($r -match '^\s*[sSyY]')
            }
        }
        if (-not $quer) { Info 'Monitor virtual pulado.' }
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
                Info 'Baixando o pacote do monitor virtual...'
                $null = Invoke-Nativo -Exe 'winget' -Argumentos 'install --id VirtualDrivers.Virtual-Display-Driver -e --silent --accept-package-agreements --accept-source-agreements' -Visivel -TimeoutSeg 900
                $pkg = & $busca
            }
            if (-not $pkg) { throw 'Pacote VirtualDrivers.Virtual-Display-Driver nao encontrado apos o winget.' }
            $devcon = Get-ChildItem -Path $pkg.FullName -Recurse -Filter 'devcon.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
            $inf = Get-ChildItem -Path (Join-Path $pkg.FullName "SignedDrivers\$arq\VDD") -Filter 'MttVDD.inf' -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $devcon -or -not $inf) { throw 'devcon.exe ou MttVDD.inf nao encontrados no pacote do monitor virtual.' }

            $nomeGpu = if ($gpu -and $gpu.Nome) { $gpu.Nome } else { (Get-GpuReal).Nome }
            $pastaVdd = 'C:\VirtualDisplayDriver'
            New-Item -ItemType Directory -Path $pastaVdd -Force | Out-Null
            $gx = [Security.SecurityElement]::Escape([string]$nomeGpu)
            $xml = "<vdd_settings><monitors><count>1</count></monitors><gpu><friendlyname>$gx</friendlyname></gpu><global><g_refresh_rate>60</g_refresh_rate><g_refresh_rate>120</g_refresh_rate></global><resolutions><resolution><width>1920</width><height>1080</height><refresh_rate>60</refresh_rate></resolution><resolution><width>2560</width><height>1440</height><refresh_rate>60</refresh_rate></resolution></resolutions><options><CustomEdid>false</CustomEdid><PreventSpoof>false</PreventSpoof><EdidCeaOverride>false</EdidCeaOverride><HardwareCursor>true</HardwareCursor><SDR10bit>false</SDR10bit><HDRPlus>false</HDRPlus><logging>false</logging><debuglogging>false</debuglogging></options></vdd_settings>"
            [IO.File]::WriteAllText((Join-Path $pastaVdd 'vdd_settings.xml'), $xml, (New-Object Text.UTF8Encoding($false)))
            $reg = 'HKLM:\SOFTWARE\MikeTheTech\VirtualDisplayDriver'
            if (-not (Test-Path $reg)) { New-Item -Path $reg -Force | Out-Null }
            Set-ItemProperty -Path $reg -Name 'VDDPATH' -Value $pastaVdd

            Info 'Instalando o driver do monitor virtual...'
            $r = Invoke-Nativo -Exe $devcon.FullName -Argumentos ('install "' + $inf.FullName + '" Root\MttVDD') -TimeoutSeg 180
            Escrever-Log ("devcon -> {0}: {1}" -f $r.Codigo, ($r.Saida -join ' | ')) -SoLog
            Start-Sleep -Seconds 5

            # Protecao contra o erro 43 na GPU real apos instalar o driver virtual.
            $gpus = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | Where-Object {
                $_.FriendlyName -notmatch 'Virtual|Basic|Parsec|MttVDD|Indirect' -and $_.InstanceId -notlike 'ROOT\*' })
            $ruins = @($gpus | Where-Object { $c = Get-ProblemCode $_.InstanceId; ($null -ne $c) -and ($c -ne 0) })
            foreach ($g in $ruins) {
                Info ("GPU '{0}' com erro ({1}); reiniciando o dispositivo..." -f $g.FriendlyName, (Get-ProblemCode $g.InstanceId))
                $null = Invoke-Nativo -Exe 'pnputil.exe' -Argumentos ('/restart-device "' + $g.InstanceId + '"') -TimeoutSeg 60
            }
            if ($ruins.Count -gt 0) { Start-Sleep -Seconds 5 }
            $aindaRuins = @($gpus | Where-Object { $c = Get-ProblemCode $_.InstanceId; ($null -ne $c) -and ($c -ne 0) })
            if ($aindaRuins.Count -gt 0) {
                $vdd = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' })
                foreach ($d in $vdd) { $null = Invoke-Nativo -Exe 'pnputil.exe' -Argumentos ('/remove-device "' + $d.InstanceId + '"') -TimeoutSeg 60 }
                Falha 'A placa de video ficou com erro apos instalar o monitor virtual. Removi o monitor virtual para proteger o PC; reinicie o Windows se a imagem estiver estranha.'
            } else {
                if ($ruins.Count -gt 0) { Ok 'Placa de video reiniciada e funcionando.' }
                if (@(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' }).Count -gt 0) { Ok 'Monitor virtual instalado.' }
                else { Aviso 'devcon terminou mas o monitor virtual nao apareceu na lista de dispositivos.' }
            }
        }
    }
} catch { Falha ("Etapa 4 (monitor virtual): " + $_.Exception.Message) }

# ---- 5. Tailscale ----
Etapa 5 $TotalEtapas 'Conectando ao Tailscale'
$tsNome = $null; $tsIp = $null
try {
    if (-not (Test-Path $Script:TailscaleExe)) { throw 'tailscale.exe nao encontrado.' }
    $svcTs = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
    if ($svcTs -and $svcTs.Status -ne 'Running') { Start-Service Tailscale; Start-Sleep -Seconds 3 }
    $st = Get-TailscaleStatusJson
    if ($st -and $st.BackendState -eq 'Running') {
        $null = Invoke-Nativo -Exe $Script:TailscaleExe -Argumentos 'set --unattended' -TimeoutSeg 30
        Ok 'Tailscale ja esta conectado (modo "unattended" garantido).'
    } else {
        $o = [IO.Path]::GetTempFileName(); $e = [IO.Path]::GetTempFileName()
        $p = Start-Process -FilePath $Script:TailscaleExe -ArgumentList 'up --unattended' -NoNewWindow -PassThru -RedirectStandardOutput $o -RedirectStandardError $e
        $null = $p.Handle
        $urlMostrada = $false
        $limite = (Get-Date).AddMinutes(10)
        Info 'Aguardando o login no Tailscale (ate 10 minutos)...'
        while (-not $p.HasExited -and (Get-Date) -lt $limite) {
            Start-Sleep -Seconds 1
            if (-not $urlMostrada) {
                $txt = ((Get-Content $o -ErrorAction SilentlyContinue) + (Get-Content $e -ErrorAction SilentlyContinue)) -join "`n"
                if ($txt -match '(https://login\.tailscale\.com/\S+|https://\S+/a/\S+)') {
                    $url = $Matches[1]
                    $urlMostrada = $true
                    Write-Host ''
                    Write-Host '    >>> Faca login neste endereco (abrindo no navegador):' -ForegroundColor Yellow
                    Write-Host "    $url" -ForegroundColor White
                    Write-Host ''
                    Escrever-Log ("URL de login: $url") -SoLog
                    try { Start-Process $url } catch { }
                }
            }
        }
        if (-not $p.HasExited) {
            try { $p.Kill() } catch { }
            Aviso 'Login no Tailscale nao concluido a tempo. Entre pelo icone do Tailscale e rode este instalador de novo.'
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
        $r = Invoke-Nativo -Exe $Script:TailscaleExe -Argumentos 'ip -4' -TimeoutSeg 20
        $tsIp = ($r.Saida | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' } | Select-Object -First 1)
        $tsNome = $st.Self.HostName
        $dns = ([string]$st.Self.DNSName).TrimEnd('.')
        Ok ("Tailscale conectado. Nome: {0}   IP: {1}" -f $tsNome, $tsIp)
        if ($dns) { Info ("Nome completo: $dns") }
    } else {
        Aviso 'Tailscale ainda nao esta conectado.'
    }
} catch { Falha ("Etapa 5 (Tailscale): " + $_.Exception.Message) }

# ---- 6. Senha de acesso + origens do painel ----
Etapa 6 $TotalEtapas 'Senha de acesso deste PC'
$senhaDefinida = $false
try {
    if (-not (Test-Path $Script:SunshineDir)) {
        Falha 'Sunshine nao encontrado; nao da para definir a senha de acesso.'
    } else {
        $precisaReiniciar = $false
        # 6a. origens (CSRF) com o nome/IP deste PC no Tailscale
        $stCsrf = Get-TailscaleStatusJson
        if ($stCsrf -and $stCsrf.BackendState -eq 'Running') {
            $origens = @(Get-OrigensCsrf -Status $stCsrf -Porta $Script:PortaPainel)
            $novas = @(Merge-CsrfOrigens -Caminho $Script:SunshineConf -Origens $origens)
            if ($novas.Count -gt 0) { Ok ("Origens do painel liberadas: {0}" -f ($novas -join ', ')); $precisaReiniciar = $true }
            else { Ok 'Origens do painel (csrf_allowed_origins) ja estavam certas.' }
        } else {
            Aviso 'Tailscale ainda nao conectado: nao liberei as origens do painel (rode o instalador de novo apos o login).'
        }

        # 6b. senha de acesso (usuario fixo "acesso")
        $usuarioAtual = Get-UsuarioSunshine
        $senha = $SenhaAcesso
        if ($senha) {
            $msg = Test-SenhaAcessoValida -Senha $senha
            if ($msg) { Aviso ("-SenhaAcesso ignorada: $msg"); $senha = '' }
        } else {
            Info 'Abrindo a janela para escolher a senha de acesso...'
            $senha = Show-SenhaAcesso -TemCredenciais ([bool]$usuarioAtual)
        }
        if ($senha) {
            if (Set-CredenciaisSunshine -Usuario $Script:UsuarioAcesso -Senha $senha) {
                $precisaReiniciar = $false   # o servico ja foi reiniciado pela troca de credenciais
                $veri = Test-SenhaLocal -Usuario $Script:UsuarioAcesso -Senha $senha
                if ($veri -eq $false) { Falha 'O Sunshine nao aceitou a senha de acesso depois de gravada. Rode o instalador de novo.' }
                else {
                    $senhaDefinida = $true
                    if ($veri) { Ok ("Senha de acesso definida e conferida (usuario '{0}')." -f $Script:UsuarioAcesso) }
                    else { Ok ("Senha de acesso definida (usuario '{0}'); nao consegui conferir agora." -f $Script:UsuarioAcesso) }
                }
            } else { Falha 'O Sunshine nao aplicou a senha de acesso (sunshine.exe --creds falhou). Veja o log.' }
        } elseif ($usuarioAtual) {
            $senhaDefinida = ($usuarioAtual -eq $Script:UsuarioAcesso)
            if ($senhaDefinida) { Ok "Mantive a senha de acesso atual (usuario '$usuarioAtual')." }
            else { Aviso ("Mantive as credenciais atuais do Sunshine (usuario '{0}'). O Conectar usa o usuario '{1}': rode o instalador de novo e escolha uma senha de acesso." -f $usuarioAtual, $Script:UsuarioAcesso) }
        } else {
            Aviso 'Nenhuma senha de acesso definida: ninguem conseguira conectar neste PC. Rode o instalador de novo e escolha uma senha.'
        }
        if ($precisaReiniciar -and (Get-Service SunshineService -ErrorAction SilentlyContinue)) {
            Restart-Service SunshineService -Force; Start-Sleep -Seconds 2; Info 'Servico do Sunshine reiniciado.'
        }
    }
} catch { Falha ("Etapa 6 (senha de acesso): " + $_.Exception.Message) }

# ---- 7. Atalhos / app Conectar ----
Etapa 7 $TotalEtapas 'Instalando o app "Conectar a outro PC"'
try {
    $origem = $PSScriptRoot
    New-Item -ItemType Directory -Path $Script:DestinoApp -Force | Out-Null
    foreach ($f in @('conectar.ps1', 'conectar.vbs', 'Conectar.bat', 'conectar.ico')) {
        $s = Join-Path $origem $f
        if (Test-Path $s) { Copy-Item -LiteralPath $s -Destination (Join-Path $Script:DestinoApp $f) -Force }
    }
    $ps1 = Join-Path $Script:DestinoApp 'conectar.ps1'
    if (-not (Test-Path $ps1)) { throw 'conectar.ps1 nao encontrado ao lado do instalador.' }
    $vbs = Join-Path $Script:DestinoApp 'conectar.vbs'
    $ico = Join-Path $Script:DestinoApp 'conectar.ico'
    $moon = Get-ChildItem -Path $env:ProgramFiles -Filter 'Moonlight.exe' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
    $icone = if (Test-Path $ico) { $ico } elseif ($moon) { $moon.FullName } else { "$env:SystemRoot\System32\imageres.dll,109" }
    $ws = New-Object -ComObject WScript.Shell
    $destinos = @(
        (Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Conectar a outro PC.lnk'),
        (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Conectar a outro PC.lnk')
    )
    foreach ($d in $destinos) {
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
        $lnk.Description = 'Conectar a outro PC via Tailscale + Moonlight'
        $lnk.Save()
        Ok ("Atalho: $d")
    }
} catch { Falha ("Etapa 7: " + $_.Exception.Message) }

# ---- 8. Resumo ----
Etapa 8 $TotalEtapas 'Resumo'
Write-Host ''
Write-Host '  ============================================================' -ForegroundColor Cyan
if ($Script:Falhas.Count -eq 0) { Write-Host '   Instalacao concluida.' -ForegroundColor Green }
else {
    Write-Host '   Instalacao concluida COM PROBLEMAS:' -ForegroundColor Red
    foreach ($f in $Script:Falhas) { Write-Host "     - $f" -ForegroundColor Red }
}
foreach ($a in $Script:Avisos) { Write-Host "     (aviso) $a" -ForegroundColor Yellow }
Write-Host ''
if ($tsIp) {
    Write-Host ("   Para acessar este PC: escolha {0} (ou {1}) no Conectar e use a senha de acesso." -f $tsNome, $tsIp) -ForegroundColor White
    if (-not $senhaDefinida) { Write-Host '     (a senha de acesso ainda NAO foi definida: veja os avisos acima)' -ForegroundColor Yellow }
} else {
    Write-Host '   Este PC ainda nao esta no Tailscale: faca login pelo icone do Tailscale e rode o instalador de novo.' -ForegroundColor Yellow
}
Write-Host ''
Write-Host '   Para acessar este PC de outro, instale este MESMO pacote no outro PC' -ForegroundColor White
Write-Host '   (mesma conta do Tailscale nos dois).' -ForegroundColor White
Write-Host '   Para acessar outro PC a partir deste: abra "Conectar a outro PC" na Area de Trabalho.' -ForegroundColor White
Write-Host '  ============================================================' -ForegroundColor Cyan
Escrever-Log ("Fim. Falhas: {0}; avisos: {1}" -f $Script:Falhas.Count, $Script:Avisos.Count) -SoLog
if ($Script:Falhas.Count -gt 0) { exit 1 }
