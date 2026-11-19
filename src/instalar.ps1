#requires -Version 5.1
<#
  Acesso Remoto - instalador (host + cliente): Sunshine + Moonlight + Tailscale.
  Idempotente: pode ser executado quantas vezes quiser.
  Parametros:
    -MonitorVirtual      instala o monitor virtual sem perguntar
    -SemMonitorVirtual   pula o monitor virtual sem perguntar
    -SomenteFuncoes      so carrega as funcoes (usado nos testes)
#>
param(
    [switch]$MonitorVirtual,
    [switch]$SemMonitorVirtual,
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
$Script:NomeRegraPainel = 'AcessoRemoto - Painel Sunshine so via Tailscale'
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
$TotalEtapas = 7
$Host.UI.RawUI.WindowTitle = 'Acesso Remoto - Instalador'
Write-Host ''
Escrever-Log '=== Acesso Remoto: instalador (Sunshine + Moonlight + Tailscale) ===' 'White'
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
            Write-Host '    O monitor virtual permite usar este PC remotamente mesmo sem monitor ligado' -ForegroundColor Gray
            Write-Host '    (ou com o monitor desligado). Instalar agora? [S/N] ' -ForegroundColor Gray -NoNewline
            try { $resp = Read-Host } catch { $resp = 'N' }
            $quer = ($resp -match '^\s*[sSyY]')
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

# ---- 6. Atalhos / app Conectar ----
Etapa 6 $TotalEtapas 'Instalando o app "Conectar a outro PC"'
try {
    $origem = $PSScriptRoot
    New-Item -ItemType Directory -Path $Script:DestinoApp -Force | Out-Null
    foreach ($f in @('conectar.ps1', 'Conectar.bat', 'conectar.ico')) {
        $s = Join-Path $origem $f
        if (Test-Path $s) { Copy-Item -LiteralPath $s -Destination (Join-Path $Script:DestinoApp $f) -Force }
    }
    $ps1 = Join-Path $Script:DestinoApp 'conectar.ps1'
    if (-not (Test-Path $ps1)) { throw 'conectar.ps1 nao encontrado ao lado do instalador.' }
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
        $lnk.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $lnk.Arguments = '-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $ps1 + '"'
        $lnk.WorkingDirectory = $Script:DestinoApp
        $lnk.IconLocation = $icone
        $lnk.Description = 'Conectar a outro PC via Tailscale + Moonlight'
        $lnk.Save()
        Ok ("Atalho: $d")
    }
} catch { Falha ("Etapa 6: " + $_.Exception.Message) }

# ---- 7. Resumo ----
Etapa 7 $TotalEtapas 'Resumo'
Write-Host ''
Write-Host '  ============================================================' -ForegroundColor Cyan
if ($Script:Falhas.Count -eq 0) { Write-Host '   Instalacao concluida.' -ForegroundColor Green }
else {
    Write-Host '   Instalacao concluida COM PROBLEMAS:' -ForegroundColor Red
    foreach ($f in $Script:Falhas) { Write-Host "     - $f" -ForegroundColor Red }
}
foreach ($a in $Script:Avisos) { Write-Host "     (aviso) $a" -ForegroundColor Yellow }
Write-Host ''
Write-Host '   Painel do Sunshine (neste PC):  https://localhost:47990' -ForegroundColor White
Write-Host '     -> no 1o acesso, crie um usuario e uma senha. O navegador avisara sobre' -ForegroundColor Gray
Write-Host '        certificado nao confiavel: e normal, pode continuar.' -ForegroundColor Gray
if ($tsIp) {
    Write-Host ("   Este PC no Tailscale:  nome {0}   IP {1}" -f $tsNome, $tsIp) -ForegroundColor White
    Write-Host '     -> digite esse nome ou IP no app "Conectar" do OUTRO PC.' -ForegroundColor Gray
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
