#requires -Version 5.1
<#
  Acesso Remoto - desinstalador. Registrado em Configuracoes > Aplicativos > Acesso Remoto.
  Abre uma janela para escolher o que remover (pede permissao de administrador sozinho).
  Parametros:
    -Idioma pt|en|es     forca o idioma (padrao: o do Windows; tambem ACESSOREMOTO_LANG)
    -AppDataOrigem <dir> pasta %APPDATA% do usuario que abriu o desinstalador (usado na elevacao)
    -Demo                monta a janela com dados ficticios, sem remover nada
    -Captura <arquivo>   com -Demo: grava a janela num PNG e sai
    -SomenteFuncoes      so carrega as funcoes (usado nos testes)
#>
param(
    [string]$Idioma = '',
    [string]$AppDataOrigem = '',
    [switch]$Demo,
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

$Script:Versao        = Get-VersaoApp
$Script:DestinoApp    = Join-Path $env:ProgramFiles 'AcessoRemoto'
$Script:PastaDados    = Join-Path $env:ProgramData 'AcessoRemoto'
$Script:ChaveDesinstalar = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\AcessoRemoto'
$Script:NomeRegraPainel  = 'AcessoRemoto - Painel Sunshine so via Tailscale'
$Script:NomesRegrasSunshine = @('AcessoRemoto - Sunshine TCP (Tailscale)', 'AcessoRemoto - Sunshine UDP (Tailscale)')
$Script:Azul     = [Drawing.Color]::FromArgb(31, 111, 235)
$Script:Vermelho = [Drawing.Color]::FromArgb(190, 30, 45)
$Script:Verde    = [Drawing.Color]::FromArgb(20, 130, 60)
$Script:UI = $null
$Script:ModoJanela = $true

# ---------------------------------------------------------------- deteccao
function Get-VddInstalado {
    return @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' })
}

# Lista o que pode ser removido. Cada item: Id, Texto, Instalado, Marcado, Fixo, Aviso.
# -Simulado monta a lista ficticia (modo -Demo).
function Get-ItensDesinstalacao {
    param([switch]$Simulado)
    $moon = $null
    if (-not $Simulado) {
        $moon = Get-ChildItem -Path $env:ProgramFiles -Filter 'Moonlight.exe' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1
    }
    $itens = @()
    $itens += [pscustomobject]@{ Id = 'app'; Texto = (T 'd.item_app'); Instalado = $true; Marcado = $true; Fixo = $true; Aviso = '' }
    $itens += [pscustomobject]@{ Id = 'sunshine'; Texto = (T 'd.item_sunshine'); Instalado = ($Simulado -or (Test-Path (Join-Path $env:ProgramFiles 'Sunshine'))); Marcado = $true; Fixo = $false; Aviso = '' }
    $itens += [pscustomobject]@{ Id = 'moonlight'; Texto = (T 'd.item_moonlight'); Instalado = ($Simulado -or [bool]$moon); Marcado = $true; Fixo = $false; Aviso = '' }
    $vdd = if ($Simulado) { $true } else { (Get-VddInstalado).Count -gt 0 }
    $itens += [pscustomobject]@{ Id = 'vdd'; Texto = (T 'd.item_vdd'); Instalado = $vdd; Marcado = $true; Fixo = $false; Aviso = '' }
    $ts = if ($Simulado) { $true } else { [bool](Get-TailscaleExe) }
    $itens += [pscustomobject]@{ Id = 'tailscale'; Texto = (T 'd.item_tailscale'); Instalado = $ts; Marcado = $false; Fixo = $false; Aviso = (T 'd.aviso_tailscale') }
    return $itens
}

# ---------------------------------------------------------------- janela
function New-JanelaDesinstalar {
    param($Itens)
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $f = New-Object System.Windows.Forms.Form
    $f.Text = (T 'd.janela_titulo')
    $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedSingle'; $f.MaximizeBox = $false
    $f.ClientSize = New-Object Drawing.Size(620, 470); $f.Font = New-Object Drawing.Font('Segoe UI', 10)
    $f.BackColor = [Drawing.Color]::FromArgb(246, 248, 250)

    $topo = New-Object System.Windows.Forms.Panel; $topo.SetBounds(0, 0, 620, 70); $topo.BackColor = $Script:Azul
    $t1 = New-Object System.Windows.Forms.Label; $t1.Text = (T 'd.banner_titulo'); $t1.ForeColor = 'White'
    $t1.Font = New-Object Drawing.Font('Segoe UI Semibold', 17); $t1.SetBounds(20, 8, 580, 34)
    $t2 = New-Object System.Windows.Forms.Label; $t2.Text = ((T 'd.banner_sub') + '   v' + $Script:Versao); $t2.ForeColor = [Drawing.Color]::FromArgb(220, 232, 255)
    $t2.SetBounds(22, 42, 580, 22)
    $topo.Controls.AddRange(@($t1, $t2)); $f.Controls.Add($topo)

    $pOp = New-Object System.Windows.Forms.Panel; $pOp.SetBounds(0, 70, 620, 400)
    $pPr = New-Object System.Windows.Forms.Panel; $pPr.SetBounds(0, 70, 620, 400); $pPr.Visible = $false
    $intro = New-Object System.Windows.Forms.Label; $intro.Text = (T 'd.intro'); $intro.SetBounds(24, 14, 572, 44)
    $pOp.Controls.Add($intro)

    $y = 62; $chks = @{}
    foreach ($it in $Itens) {
        if ($it.Id -eq 'vdd' -and -not $it.Instalado) { continue }   # monitor virtual: so aparece se existir
        $c = New-Object System.Windows.Forms.CheckBox
        $c.Text = $it.Texto
        $c.SetBounds(28, $y, 568, 44)
        if (-not $it.Instalado) { $c.Text = ($it.Texto + '  ' + (T 'd.nao_instalado')); $c.Checked = $false; $c.Enabled = $false }
        else { $c.Checked = [bool]$it.Marcado; if ($it.Fixo) { $c.Enabled = $false } }
        $pOp.Controls.Add($c); $chks[$it.Id] = $c
        $y += 46
        if ($it.Aviso -and $it.Instalado) {
            $a = New-Object System.Windows.Forms.Label; $a.Text = $it.Aviso; $a.ForeColor = $Script:Vermelho
            $a.Font = New-Object Drawing.Font('Segoe UI', 9); $a.SetBounds(48, ($y - 6), 548, 40)
            $pOp.Controls.Add($a); $y += 40
        }
    }
    $btDes = New-Object System.Windows.Forms.Button; $btDes.Text = (T 'd.desinstalar'); $btDes.SetBounds(380, 346, 130, 36)
    $btDes.FlatStyle = 'Flat'; $btDes.BackColor = $Script:Vermelho; $btDes.ForeColor = 'White'; $btDes.FlatAppearance.BorderSize = 0
    $btCan = New-Object System.Windows.Forms.Button; $btCan.Text = (T 'g.cancelar'); $btCan.SetBounds(518, 346, 78, 36)
    $pOp.Controls.AddRange(@($btDes, $btCan))

    $barra = New-Object System.Windows.Forms.ProgressBar; $barra.SetBounds(24, 18, 572, 18); $barra.Minimum = 0; $barra.Maximum = 100
    $stat = New-Object System.Windows.Forms.Label; $stat.SetBounds(24, 44, 572, 24)
    $log = New-Object System.Windows.Forms.TextBox; $log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'
    $log.SetBounds(24, 76, 572, 260); $log.BackColor = 'White'; $log.Font = New-Object Drawing.Font('Consolas', 9)
    $btFim = New-Object System.Windows.Forms.Button; $btFim.Text = (T 'g.fechar'); $btFim.SetBounds(480, 346, 116, 36); $btFim.Enabled = $false
    $pPr.Controls.AddRange(@($barra, $stat, $log, $btFim))
    $f.Controls.AddRange(@($pOp, $pPr))

    $Script:UI = @{ Form = $f; PnlOp = $pOp; PnlProg = $pPr; Chk = $chks; BtDes = $btDes; BtCan = $btCan; Barra = $barra; Status = $stat; Log = $log; BtFim = $btFim }
    $Script:Cancelou = $false; $Script:Confirmou = $false; $Script:Rodando = $false
    $btCan.Add_Click({ $Script:Cancelou = $true; $Script:UI.Form.Close() })
    $btDes.Add_Click({ $Script:Confirmou = $true })
    $btFim.Add_Click({ $Script:UI.Form.Close() })
    $f.Add_FormClosing({ param($s, $e) if ($Script:Rodando) { $e.Cancel = $true } })
    return $f
}

function Add-Linha {
    param([string]$Texto)
    if ($Script:UI) { $Script:UI.Log.AppendText($Texto + "`r`n"); [System.Windows.Forms.Application]::DoEvents() }
}

function Set-StatusUi {
    param([string]$Texto, [int]$Pct = -1)
    if ($Script:UI) {
        $Script:UI.Status.Text = $Texto
        if ($Pct -ge 0) { $Script:UI.Barra.Value = [Math]::Min(100, $Pct) }
        [System.Windows.Forms.Application]::DoEvents()
    }
}

# ---------------------------------------------------------------- acoes
function Remove-ProgramaWinget {
    param([string]$Id, [string]$Nome)
    $r = Invoke-Nativo -Exe 'winget' -Argumentos ("uninstall --id {0} -e --silent --accept-source-agreements" -f $Id) -TimeoutSeg 900
    # -1978335212 (0x8A150014) = pacote nao encontrado (ja removido)
    if ($r.Expirou) { Add-Linha ('  ' + [char]0x26A0 + ' ' + (T 'd.log_demorou' $Nome)); return $false }
    if ($r.Codigo -eq 0 -or $r.Codigo -eq -1978335212) { Add-Linha ('  ' + [char]0x2713 + ' ' + (T 'd.log_removido' $Nome)); return $true }
    Add-Linha ('  ' + [char]0x2717 + ' ' + (T 'd.log_falhou' $Nome $r.Codigo)); return $false
}

function Remove-MonitorVirtual {
    $ok = $true
    foreach ($d in (Get-VddInstalado)) {
        $r = Invoke-Nativo -Exe 'pnputil.exe' -Argumentos ('/remove-device "' + $d.InstanceId + '"') -TimeoutSeg 90
        if ($r.Codigo -ne 0 -and $r.Codigo -ne 3010) { $ok = $false }
    }
    Remove-Item 'C:\VirtualDisplayDriver' -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item 'HKLM:\SOFTWARE\MikeTheTech\VirtualDisplayDriver' -Recurse -Force -ErrorAction SilentlyContinue
    $null = Invoke-Nativo -Exe 'winget' -Argumentos 'uninstall --id VirtualDrivers.Virtual-Display-Driver -e --silent' -TimeoutSeg 300
    if ($ok) { Add-Linha ('  ' + [char]0x2713 + ' ' + (T 'd.log_removido' (T 'd.nome_vdd'))) }
    else { Add-Linha ('  ' + [char]0x2717 + ' ' + (T 'd.log_vdd_falhou')) }
    return $ok
}

# Remove o proprio Acesso Remoto: atalhos, regra de firewall, registro, dados do usuario e a pasta do programa.
function Remove-AcessoRemoto {
    param([string]$AppData = $env:APPDATA)
    Set-Location $env:TEMP
    foreach ($pasta in @([Environment]::GetFolderPath('CommonDesktopDirectory'), [Environment]::GetFolderPath('CommonPrograms'),
                         [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
        foreach ($n in (Get-TextoTodosIdiomas 'i.atalho_nome')) {
            $p = Join-Path $pasta ($n + '.lnk')
            if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
        }
    }
    Add-Linha ('  ' + [char]0x2713 + ' ' + (T 'd.log_atalhos'))
    try { Get-NetFirewallRule -DisplayName $Script:NomeRegraPainel -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue } catch { }
    Add-Linha ('  ' + [char]0x2713 + ' ' + (T 'd.log_firewall'))
    foreach ($nr in $Script:NomesRegrasSunshine) {
        try { Get-NetFirewallRule -DisplayName $nr -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue } catch { }
    }
    Add-Linha ('  ' + [char]0x2713 + ' ' + (T 'd.log_firewall_sunshine'))
    Remove-Item $Script:ChaveDesinstalar -Recurse -Force -ErrorAction SilentlyContinue
    if ($AppData) { Remove-Item (Join-Path $AppData 'AcessoRemoto') -Recurse -Force -ErrorAction SilentlyContinue }
    Remove-Item (Join-Path $env:APPDATA 'AcessoRemoto') -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $env:LOCALAPPDATA 'AcessoRemoto') -Recurse -Force -ErrorAction SilentlyContinue
    Add-Linha ('  ' + [char]0x2713 + ' ' + (T 'd.log_dados'))
    Remove-Item $Script:PastaDados -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item $Script:DestinoApp -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path $Script:DestinoApp) {
        # arquivo em uso: apaga logo depois que este processo terminar
        Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -WindowStyle Hidden -ArgumentList ('/c ping -n 4 127.0.0.1 >nul & rd /s /q "' + $Script:DestinoApp + '"')
    }
    Add-Linha ('  ' + [char]0x2713 + ' ' + (T 'd.log_pasta'))
}

# ---------------------------------------------------------------- demonstracao
function Invoke-Demo {
    param([string]$Png)
    $itens = Get-ItensDesinstalacao -Simulado
    $f = New-JanelaDesinstalar -Itens $itens
    if ($Png) { Save-FormPng -Form $f -Caminho $Png; Get-TextosForm $f | ForEach-Object { Write-Output ("TXT: " + $_) }; $f.Dispose(); Write-Output "OK: $Png" }
    else { [void]$f.ShowDialog() }
}

if ($SomenteFuncoes) { return }
if ($Demo) { Invoke-Demo -Png $Captura; return }

# ---------------------------------------------------------------- execucao
if (-not (Test-Admin)) {
    try {
        $a = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "{0}" -AppDataOrigem "{1}" -Idioma {2}' -f $PSCommandPath, $env:APPDATA, $Script:IdiomaAtual
        Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $a -Verb RunAs
        exit 0
    } catch {
        try { [void][System.Windows.Forms.MessageBox]::Show((T 'd.precisa_admin'), (T 'd.janela_titulo'), 'OK', 'Warning') } catch { }
        exit 1
    }
}

try {
    Set-Location $env:TEMP
    $itens = Get-ItensDesinstalacao
    $f = New-JanelaDesinstalar -Itens $itens
    $f.TopMost = $true; $f.Show(); $f.Activate(); $f.TopMost = $false
    while (-not $Script:Confirmou -and -not $Script:Cancelou) { Wait-Ui 100 }
    if ($Script:Cancelou) { exit 0 }

    # escolhas
    $q = @{}
    foreach ($k in $Script:UI.Chk.Keys) { $q[$k] = ($Script:UI.Chk[$k].Checked -and $Script:UI.Chk[$k].Enabled) -or ($k -eq 'app') }
    $lista = @(T 'd.item_app_curto')
    if ($q['sunshine']) { $lista += 'Sunshine' }
    if ($q['moonlight']) { $lista += 'Moonlight' }
    if ($q['vdd']) { $lista += (T 'd.nome_vdd') }
    if ($q['tailscale']) { $lista += 'Tailscale' }
    $txt = (T 'd.confirma' ($lista -join "`n  - "))
    if ($q['tailscale']) { $txt += "`n`n" + (T 'd.aviso_tailscale') }
    $resp = [System.Windows.Forms.MessageBox]::Show($Script:UI.Form, $txt, (T 'd.janela_titulo'), 'YesNo', 'Warning', 'Button2')
    if ($resp -ne 'Yes') { $Script:Confirmou = $false; if ($Script:UI.Form.Visible) { $Script:UI.Form.Close() }; exit 0 }

    $Script:Rodando = $true
    $Script:UI.PnlOp.Visible = $false; $Script:UI.PnlProg.Visible = $true
    $Script:UI.Form.ControlBox = $false
    $total = 1 + [int]$q['sunshine'] + [int]$q['moonlight'] + [int]$q['vdd'] + [int]$q['tailscale']
    $feitos = 0; $falhou = $false
    $passo = { param($txt) Set-StatusUi $txt ([int](100 * $feitos / $total)); Add-Linha (([string][char]0x25B6) + ' ' + $txt) }

    if ($q['sunshine']) {
        & $passo (T 'd.rem_sunshine')
        try { Stop-Service SunshineService -Force -ErrorAction SilentlyContinue; Wait-Ui 1500 } catch { }
        if (-not (Remove-ProgramaWinget 'LizardByte.Sunshine' 'Sunshine')) { $falhou = $true }
        $feitos++
    }
    if ($q['moonlight']) {
        & $passo (T 'd.rem_moonlight')
        if (-not (Remove-ProgramaWinget 'MoonlightGameStreamingProject.Moonlight' 'Moonlight')) { $falhou = $true }
        $feitos++
    }
    if ($q['vdd']) {
        & $passo (T 'd.rem_vdd')
        if (-not (Remove-MonitorVirtual)) { $falhou = $true }
        $feitos++
    }
    if ($q['tailscale']) {
        & $passo (T 'd.rem_tailscale')
        if (-not (Remove-ProgramaWinget 'Tailscale.Tailscale' 'Tailscale')) { $falhou = $true }
        $feitos++
    }
    & $passo (T 'd.rem_app')
    Remove-AcessoRemoto -AppData $AppDataOrigem
    $feitos++

    Set-StatusUi $(if ($falhou) { T 'd.fim_problemas' } else { T 'd.fim_ok' }) 100
    $Script:UI.Status.ForeColor = $(if ($falhou) { $Script:Vermelho } else { $Script:Verde })
    $Script:Rodando = $false
    $Script:UI.Form.ControlBox = $true; $Script:UI.BtFim.Enabled = $true
    while ($Script:UI.Form.Visible) { Wait-Ui 150 }
    if ($falhou) { exit 1 }
} catch {
    try { [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, (T 'd.janela_titulo'), 'OK', 'Error') } catch { }
    exit 1
}
