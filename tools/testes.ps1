#requires -Version 5.1
<#
  Testes do Acesso Remoto. NAO instala nada, NAO usa UAC e NAO altera servicos, firewall nem HKLM.
  Usa uma chave temporaria em HKCU (apagada no fim) e janelas em modo -Demo (dados ficticios).
  Uso:  powershell -STA -File tools\testes.ps1 [-ComBuild]
#>
param([switch]$ComBuild)
$ErrorActionPreference = 'Stop'
$raiz = Split-Path -Parent $PSScriptRoot
$src = Join-Path $raiz 'src'
$Script:Falhou = 0; $Script:Passou = 0
function Verifica {
    param([string]$Nome, [bool]$Condicao, [string]$Detalhe = '')
    if ($Condicao) { $Script:Passou++; Write-Host ("  PASSOU  " + $Nome) -ForegroundColor Green }
    else { $Script:Falhou++; Write-Host ("  FALHOU  " + $Nome + $(if ($Detalhe) { '  -> ' + $Detalhe } else { '' })) -ForegroundColor Red }
}

# ---------------------------------------------------------------- 1. parse + BOM
Write-Host '[1] Parse dos .ps1 e codificacao' -ForegroundColor Cyan
$todos = @(Get-ChildItem $src, (Join-Path $raiz 'tools') -Filter *.ps1 -File) + @(Get-Item (Join-Path $raiz 'build.ps1'))
foreach ($f in $todos) {
    $e = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e)
    Verifica ("parse " + $f.Name) (@($e).Count -eq 0) (@($e | ForEach-Object { 'L' + $_.Extent.StartLineNumber + ': ' + $_.Message }) -join ' | ')
    $b = [IO.File]::ReadAllBytes($f.FullName)
    Verifica ("BOM UTF-8 " + $f.Name) ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
}

# ---------------------------------------------------------------- 2. chaves de idioma
Write-Host '[2] Chaves de idioma' -ForegroundColor Cyan
. (Join-Path $src 'idioma.ps1')
$usadas = @{}
$dinamicas = @()
foreach ($f in Get-ChildItem $src -Filter *.ps1 -File) {
    $txt = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
    foreach ($m in [regex]::Matches($txt, "\b(?:T|Get-TextoTodosIdiomas)\s+'([a-z]\.[a-z0-9_]+)'")) { $usadas[$m.Groups[1].Value] = $f.Name }
    foreach ($m in [regex]::Matches($txt, '(?<![\w-])T\s+(?:"|\$|\()')) { $dinamicas += ($f.Name + ': ' + $m.Value) }
}
Verifica ("nenhuma chave dinamica (T com variavel/aspas duplas)") ($dinamicas.Count -eq 0) ($dinamicas -join '; ')
Write-Host ("  chaves usadas no codigo: {0}" -f $usadas.Count)
$tabelas = @{}
foreach ($l in 'pt', 'en', 'es') { $tabelas[$l] = @($Script:Textos[$l].Keys) }
foreach ($l in 'pt', 'en', 'es') {
    $faltam = @($usadas.Keys | Where-Object { $tabelas[$l] -notcontains $_ })
    Verifica ("todas as chaves usadas existem em " + $l) ($faltam.Count -eq 0) ($faltam -join ', ')
}
$uniao = @($tabelas.pt + $tabelas.en + $tabelas.es | Select-Object -Unique)
foreach ($l in 'pt', 'en', 'es') {
    $faltam = @($uniao | Where-Object { $tabelas[$l] -notcontains $_ })
    Verifica ("tabela $l tem o mesmo conjunto de chaves (" + $tabelas[$l].Count + ")") ($faltam.Count -eq 0) ($faltam -join ', ')
}
$naoUsadas = @($uniao | Where-Object { -not $usadas.ContainsKey($_) })
Write-Host ("  (informativo) chaves nas tabelas sem uso no codigo: {0} {1}" -f $naoUsadas.Count, ($naoUsadas -join ', '))
$difPh = @()
foreach ($k in $Script:Textos['pt'].Keys) {
    $ref = @([regex]::Matches($Script:Textos['pt'][$k], '\{(\d+)\}') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique) -join ','
    foreach ($l in 'en', 'es') {
        $v = $Script:Textos[$l][$k]
        $x = @([regex]::Matches([string]$v, '\{(\d+)\}') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique) -join ','
        if ($x -ne $ref) { $difPh += "$k($l)" }
    }
}
Verifica 'mesmos marcadores {0} {1} nas 3 traducoes' ($difPh.Count -eq 0) ($difPh -join ', ')
Set-Idioma 'es'; Verifica 'T com argumentos (es)' ((T 'i.prog_ja' 'Sunshine') -eq 'Sunshine ya instalado.')
Set-Idioma 'xx'; Verifica "idioma desconhecido cai em en" ($Script:IdiomaAtual -eq 'en')
$env:ACESSOREMOTO_LANG = 'pt'; Set-Idioma ''; Verifica 'ACESSOREMOTO_LANG=pt' ($Script:IdiomaAtual -eq 'pt'); Remove-Item Env:\ACESSOREMOTO_LANG
Set-Idioma 'pt'; Verifica 'T com chave inexistente devolve a chave' ((T 'nao.existe') -eq 'nao.existe')

# ---------------------------------------------------------------- 3. funcoes puras
Write-Host '[3] Funcoes puras' -ForegroundColor Cyan
. (Join-Path $src 'comum.ps1')
Verifica 'versao.txt unica = 1.3.1' ((Get-VersaoApp -Pasta $src) -eq '1.3.1') (Get-VersaoApp -Pasta $src)
Verifica '1.10.0 > 1.9.0' ((Compare-Versao '1.10.0' '1.9.0') -eq 1)
Verifica 'v1.2.0 = 1.2.0' ((Compare-Versao 'v1.2.0' '1.2.0') -eq 0)
Verifica '1.2 = 1.2.0 (completa com zeros)' ((Compare-Versao '1.2' '1.2.0') -eq 0)
Verifica '1.1.9 < 1.2.0' ((Compare-Versao '1.1.9' '1.2.0') -eq -1)
Verifica 'v2.0.0-beta.1 > 1.9.9' ((Compare-Versao 'v2.0.0-beta.1' '1.9.9') -eq 1)
Verifica 'lixo nao quebra' ((Compare-Versao 'abc' '1.0.0') -eq 0)
Verifica 'Test-NovaVersao v1.3.0 vs 1.2.0' (Test-NovaVersao 'v1.3.0' '1.2.0')
Verifica 'Test-NovaVersao v1.2.0 vs 1.2.0 = falso' (-not (Test-NovaVersao 'v1.2.0' '1.2.0'))
$rel = '{"tag_name":"v1.10.0","html_url":"https://github.com/otosco/AcessoRemoto/releases/tag/v1.10.0"}' | ConvertFrom-Json
$av = Get-AvisoAtualizacao -Release $rel -VersaoLocal '1.9.0'
Verifica 'aviso de atualizacao (JSON simulado)' ($av -and $av.Versao -eq '1.10.0' -and $av.Url -like 'https://github.com/*')
Verifica 'sem aviso quando e a mesma versao' ($null -eq (Get-AvisoAtualizacao -Release $rel -VersaoLocal '1.10.0'))
Verifica 'sem aviso com release nula (sem rede)' ($null -eq (Get-AvisoAtualizacao -Release $null -VersaoLocal '1.0.0'))
$relRuim = '{"tag_name":"v9.0.0","html_url":"http://malicioso.example/x"}' | ConvertFrom-Json
Verifica 'URL fora do github.com e trocada' ((Get-AvisoAtualizacao -Release $relRuim -VersaoLocal '1.0.0').Url -like 'https://github.com/otosco/*')

$jsonTs = '{"BackendState":"Running","Self":{"HostName":"escritorio","DNSName":"escritorio.exemplo.ts.net.","TailscaleIPs":["fd7a:115c:a1e0::1","100.101.102.103"]},"Peer":{"k1":{"HostName":"casa-sala","DNSName":"casa-sala.exemplo.ts.net.","TailscaleIPs":["100.101.102.104"],"Online":true},"k2":{"HostName":"notebook","DNSName":"notebook.exemplo.ts.net.","TailscaleIPs":["100.101.102.105"],"Online":false}}}'
$self = Get-SelfTailscale $jsonTs
Verifica 'Self: nome' ($self.Nome -eq 'escritorio')
Verifica 'Self: IPv4 (ignora IPv6)' ($self.IP -eq '100.101.102.103')
Verifica 'Self: "nome (IP)"' ($self.Completo -eq 'escritorio (100.101.102.103)')
Verifica 'Self: JSON vazio/invalido nao quebra' ($null -eq (Get-SelfTailscale '{}').Nome -and $null -eq (Get-SelfTailscale 'lixo').Nome)
Verifica 'Self: sem HostName usa o DNS' ((Get-SelfTailscale '{"Self":{"DNSName":"meupc.x.ts.net.","TailscaleIPs":["100.1.2.3"]}}').Nome -eq 'meupc')

. (Join-Path $src 'conectar.ps1') -SomenteFuncoes -Idioma en
$ts = ConvertFrom-TailscaleStatus -Json $jsonTs
Verifica 'ConvertFrom-TailscaleStatus: estado/Self/peers' ($ts.Estado -eq 'Running' -and $ts.NomeEsteMicro -eq 'escritorio' -and $ts.IpEsteMicro -eq '100.101.102.103' -and $ts.Peers.Count -eq 2)
Verifica 'peers: online primeiro, texto traduzido (en)' ($ts.Peers[0].HostName -eq 'casa-sala' -and $ts.Peers[0].Texto -like '*online' -and $ts.Peers[1].Texto -like '*offline')

# --- parear celular: escolha do pedido (JSON simulado do GET /api/pin)
function Get-Sel([string]$j, [string[]]$meus) { Select-PedidoCelular -Pedidos @((($j | ConvertFrom-Json).pairings)) -MeusIps $meus }
$meusIps = @('192.168.0.10', '100.101.102.103')
$s1 = Get-Sel '{"pairings":[{"id":"a1","address":"100.101.102.50","name":"Pixel"}]}' $meusIps
Verifica 'celular: um pedido do celular -> um' ($s1.Estado -eq 'um' -and $s1.Pedido.id -eq 'a1' -and $s1.Pedido.name -eq 'Pixel')
$s2 = Get-Sel '{"pairings":[{"id":"p1","address":"127.0.0.1","name":"PC"},{"id":"c1","address":"100.101.102.50","name":"iPhone"}]}' $meusIps
Verifica 'celular: pedido do proprio PC (127.0.0.1) + celular -> so o celular' ($s2.Estado -eq 'um' -and $s2.Pedido.id -eq 'c1')
$s2b = Get-Sel '{"pairings":[{"id":"p2","address":"::ffff:100.101.102.103","name":"PC"},{"id":"c1","address":"::ffff:100.101.102.50","name":"iPhone"}]}' $meusIps
Verifica 'celular: pedido do PC via Tailscale (::ffff:) descartado' ($s2b.Estado -eq 'um' -and $s2b.Pedido.id -eq 'c1')
$s3 = Get-Sel '{"pairings":[{"id":"c1","address":"100.101.102.50","name":"iPhone"},{"id":"c2","address":"100.101.102.51","name":"Galaxy"}]}' $meusIps
Verifica 'celular: dois celulares -> varios (lista para escolher)' ($s3.Estado -eq 'varios' -and $s3.Candidatos.Count -eq 2 -and $null -eq $s3.Pedido)
$s4 = Get-Sel '{"pairings":[]}' $meusIps
Verifica 'celular: nenhum pedido -> nenhum' ($s4.Estado -eq 'nenhum' -and $s4.Candidatos.Count -eq 0)
$s5 = Get-Sel '{"pairings":[{"id":"p1","address":"192.168.0.10","name":"PC"}]}' $meusIps
Verifica 'celular: so pedido do proprio PC -> nenhum' ($s5.Estado -eq 'nenhum')

# --- diagnostico quando a porta nao responde (JSON simulado do "tailscale status --json")
function Get-Diag([string]$alvo, [string]$json = $jsonTs) { (Get-DiagnosticoHost -HostAlvo $alvo -Json $json).Estado }
Verifica 'diagnostico: peer online (por IP)' ((Get-Diag '100.101.102.104') -eq 'online')
Verifica 'diagnostico: peer online (por nome curto)' ((Get-Diag 'casa-sala') -eq 'online' -and (Get-Diag 'CASA-SALA') -eq 'online')
Verifica 'diagnostico: peer online (por DNS, com ponto final)' ((Get-Diag 'casa-sala.exemplo.ts.net.') -eq 'online')
Verifica 'diagnostico: peer offline (IP, nome e DNS)' ((Get-Diag '100.101.102.105') -eq 'offline' -and (Get-Diag 'notebook') -eq 'offline' -and (Get-Diag 'notebook.exemplo.ts.net') -eq 'offline')
Verifica 'diagnostico: peer inexistente (IP e nome) -> offline' ((Get-Diag '100.101.102.199') -eq 'offline' -and (Get-Diag 'naoexiste') -eq 'offline')
Verifica 'diagnostico: alvo que nao e do Tailscale -> generico' ((Get-Diag '192.168.0.50') -eq 'generico' -and (Get-Diag 'pc.local') -eq 'generico')
Verifica 'diagnostico: JSON vazio/invalido -> generico' ((Get-Diag 'casa-sala' '') -eq 'generico' -and (Get-Diag 'casa-sala' 'lixo') -eq 'generico')
$dg = Get-DiagnosticoHost -HostAlvo '100.101.102.104' -Json $jsonTs
Verifica 'diagnostico: nome do peer vem do JSON' ($dg.Nome -eq 'casa-sala')
Verifica 'mensagem: offline cita o PC e o Tailscale' ((Get-MensagemSemResposta -Diagnostico (Get-DiagnosticoHost -HostAlvo 'notebook' -Json $jsonTs) -HostAlvo 'notebook') -eq 'notebook is off or disconnected from Tailscale.')
Verifica 'mensagem: online cita o Sunshine e o instalador' ((Get-MensagemSemResposta -Diagnostico $dg -HostAlvo '100.101.102.104') -like 'casa-sala is online, but its Sunshine did not answer.*run the Acesso Remoto installer again*')
Verifica 'mensagem: generico mantem c.sem_resposta' ((Get-MensagemSemResposta -Diagnostico (Get-DiagnosticoHost -HostAlvo '192.168.0.50' -Json $jsonTs) -HostAlvo '192.168.0.50') -eq (T 'c.sem_resposta' '192.168.0.50'))

# --- GET contra o painel local com usuario/senha de teste (nao altera nada); sem Sunshine local o estado e 'erro'
$t0 = Get-Date
$g401 = Get-PedidosPin -HostAlvo '127.0.0.1' -Usuario 'x_teste' -Senha 'senha-errada-123' -TimeoutSeg 6
$dt = ((Get-Date) - $t0).TotalSeconds
Write-Host ("  (informativo) GET 127.0.0.1:47990 com senha errada -> estado '{0}' em {1:N1}s {2}" -f $g401.Estado, $dt, $g401.Detalhe)
Verifica 'GET /api/pin com senha errada nao trava e nao devolve pedidos' ($dt -lt 12 -and $g401.Estado -in @('senha', 'erro') -and @($g401.Pedidos).Count -eq 0)

# --- QR: matriz e desenho (a leitura por decodificador independente foi validada a parte)
Enable-QrCodigo
$qm = [AcessoRemotoQr]::Codificar('100.101.102.103')
Verifica 'QR: IP de 15 bytes -> versao 2 (25x25)' ($qm.GetLength(0) -eq 25 -and $qm.GetLength(1) -eq 25)
Verifica 'QR: finder 7x7 nos tres cantos' ($qm[0,0] -and $qm[0,6] -and $qm[6,0] -and $qm[6,6] -and -not $qm[1,1] -and $qm[2,2] -and $qm[0,18] -and $qm[18,0])
Verifica 'QR: versao 1 (texto curto = 21x21) e versao 3 (40 bytes = 29x29)' (([AcessoRemotoQr]::Codificar('abc')).GetLength(0) -eq 21 -and ([AcessoRemotoQr]::Codificar('a' * 40)).GetLength(0) -eq 29)
$erroQr = $false; try { [void][AcessoRemotoQr]::Codificar('a' * 43) } catch { $erroQr = $true }
Verifica 'QR: texto acima de 42 bytes e recusado' $erroQr
Add-Type -AssemblyName System.Drawing
$bq = New-QrBitmap -Texto '100.101.102.103' -Lado 148
Verifica 'QR: bitmap quadrado com borda branca' ($bq.Width -eq $bq.Height -and $bq.Width -le 148 -and $bq.GetPixel(0, 0).ToArgb() -eq [Drawing.Color]::White.ToArgb() -and $bq.GetPixel(4 * 4, 4 * 4).ToArgb() -eq [Drawing.Color]::Black.ToArgb())
$bq.Dispose()

. (Join-Path $src 'instalar.ps1') -SomenteFuncoes -Idioma pt
$chaveTeste = 'HKCU:\Software\AcessoRemotoTeste_' + [guid]::NewGuid().ToString('N')
try {
    Set-RegistroDesinstalacao -Caminho $chaveTeste -Versao '1.2.0' -Pasta 'C:\Program Files\AcessoRemoto' -Icone 'C:\x\Moonlight.exe'
    $k = Get-ItemProperty $chaveTeste
    Verifica 'Uninstall: DisplayName/Version/Publisher' ($k.DisplayName -eq 'Acesso Remoto' -and $k.DisplayVersion -eq '1.2.0' -and $k.Publisher -eq 'AcessoRemoto')
    Verifica 'Uninstall: InstallLocation/DisplayIcon' ($k.InstallLocation -eq 'C:\Program Files\AcessoRemoto' -and $k.DisplayIcon -eq 'C:\x\Moonlight.exe')
    Verifica 'Uninstall: NoModify/NoRepair = 1' ($k.NoModify -eq 1 -and $k.NoRepair -eq 1)
    Verifica 'Uninstall: UninstallString roda desinstalar.ps1' ($k.UninstallString -like '*powershell.exe*' -and $k.UninstallString -like '*desinstalar.ps1"')
} finally { Remove-Item $chaveTeste -Recurse -Force -ErrorAction SilentlyContinue }
Verifica 'chave de teste apagada' (-not (Test-Path $chaveTeste))
Verifica 'chave real (HKLM) usada pelo instalador' ($Script:ChaveDesinstalar -eq 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\AcessoRemoto')
Verifica 'Test-SenhaAcessoValida (pt)' ((Test-SenhaAcessoValida 'abc') -like '*6 caracteres*' -and (Test-SenhaAcessoValida 'abcdef') -eq '' -and (Test-SenhaAcessoValida 'abcdef' 'abcdeg') -like '*iguais*')

# --- portas e regras de firewall do Sunshine (so funcoes puras: nada de New-NetFirewallRule)
$p0 = Get-PortasSunshine
Verifica 'portas padrao (47989): TCP 47984,47989,47990,48010' (($p0.Tcp -join ',') -eq '47984,47989,47990,48010' -and $p0.Painel -eq 47990)
Verifica 'portas padrao (47989): UDP 47998,47999,48000,48002,48010' (($p0.Udp -join ',') -eq '47998,47999,48000,48002,48010')
$p1 = Get-PortasSunshine -PortaBase 50000
Verifica 'portas com base 50000: TCP N-5,N,N+1,N+21' (($p1.Tcp -join ',') -eq '49995,50000,50001,50021' -and $p1.Painel -eq 50001)
Verifica 'portas com base 50000: UDP N+9,N+10,N+11,N+13,N+21' (($p1.Udp -join ',') -eq '50009,50010,50011,50013,50021')
$tmpConf = [IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllLines($tmpConf, [string[]]@('# port = 1234', 'encoder = nvenc', 'port = 50000'))
    Verifica 'Get-PortaBaseSunshine le "port = N" (ignora comentario)' ((Get-PortaBaseSunshine -Arquivo $tmpConf) -eq 50000)
    [IO.File]::WriteAllLines($tmpConf, [string[]]@('encoder = nvenc'))
    Verifica 'Get-PortaBaseSunshine sem a chave -> 47989' ((Get-PortaBaseSunshine -Arquivo $tmpConf) -eq 47989)
    [IO.File]::WriteAllLines($tmpConf, [string[]]@('port = abc'))
    Verifica 'Get-PortaBaseSunshine com valor invalido -> 47989' ((Get-PortaBaseSunshine -Arquivo $tmpConf) -eq 47989)
    [IO.File]::WriteAllLines($tmpConf, [string[]]@('port = 80'))
    Verifica 'Get-PortaBaseSunshine com porta fora da faixa -> 47989' ((Get-PortaBaseSunshine -Arquivo $tmpConf) -eq 47989)
    Verifica 'Get-PortaBaseSunshine sem arquivo -> 47989' ((Get-PortaBaseSunshine -Arquivo ($tmpConf + '.nao')) -eq 47989)
} finally { Remove-Item $tmpConf -Force -ErrorAction SilentlyContinue }
$rg = @(Get-ParametrosRegrasSunshine)
Verifica 'regras: duas (TCP e UDP) com os nomes combinados' ($rg.Count -eq 2 -and $rg[0].DisplayName -eq 'AcessoRemoto - Sunshine TCP (Tailscale)' -and $rg[1].DisplayName -eq 'AcessoRemoto - Sunshine UDP (Tailscale)')
Verifica 'regras: Inbound/Allow/Profile Any' (@($rg | Where-Object { $_.Direction -eq 'Inbound' -and $_.Action -eq 'Allow' -and $_.Profile -eq 'Any' }).Count -eq 2)
Verifica 'regras: portas TCP e UDP' (($rg[0].LocalPort -join ',') -eq '47984,47989,47990,48010' -and $rg[0].Protocol -eq 'TCP' -and ($rg[1].LocalPort -join ',') -eq '47998,47999,48000,48002,48010' -and $rg[1].Protocol -eq 'UDP')
Verifica 'regras: remoto = so Tailscale (IPv4 + IPv6)' ((@($rg | Where-Object { ($_.RemoteAddress -join ',') -eq '100.64.0.0/10,fd7a:115c:a1e0::/48' }).Count) -eq 2)
$rg4 = @(Get-ParametrosRegrasSunshine -SoIPv4)
Verifica 'regras: fallback so IPv4' (@($rg4 | Where-Object { ($_.RemoteAddress -join ',') -eq '100.64.0.0/10' }).Count -eq 2)
Verifica 'regras: porta base 50000 muda as portas' (((Get-ParametrosRegrasSunshine -PortaBase 50000)[0].LocalPort -join ',') -eq '49995,50000,50001,50021')
$cmdFw = Get-Command New-NetFirewallRule -ErrorAction SilentlyContinue
if ($cmdFw) {
    $semParam = @($rg | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique | Where-Object { $cmdFw.Parameters.Keys -notcontains $_ })
    Verifica 'regras: todos os campos sao parametros validos de New-NetFirewallRule' ($semParam.Count -eq 0) ($semParam -join ',')
}
Verifica 'normalizacao: mascara -> prefixo' ((ConvertTo-EnderecoNormalizado '100.64.0.0/255.192.0.0') -eq '100.64.0.0/10' -and (ConvertTo-EnderecoNormalizado 'FD7A:115C:A1E0::/48') -eq 'fd7a:115c:a1e0::/48')
$sigA = Get-AssinaturaRegra -Direction 'Inbound' -Action 'Allow' -Protocol 'TCP' -LocalPort @('48010', '47984') -RemoteAddress @('fd7a:115c:a1e0::/48', '100.64.0.0/255.192.0.0') -Profile 'Any'
$sigB = Get-AssinaturaRegra -Direction $rg[0].Direction -Action $rg[0].Action -Protocol $rg[0].Protocol -LocalPort @('47984', '48010') -RemoteAddress $rg[0].RemoteAddress -Profile $rg[0].Profile
$sigC = Get-AssinaturaRegra -Direction 'Inbound' -Action 'Allow' -Protocol 'TCP' -LocalPort @('47984', '48010', '47989') -RemoteAddress @('100.64.0.0/10') -Profile 'Any'
Verifica 'assinatura: igual independe de ordem e formato da mascara' ($sigA -eq $sigB)
Verifica 'assinatura: portas/enderecos diferentes -> diferente (regra seria recriada)' ($sigA -ne $sigC)
$desinstTxt = [IO.File]::ReadAllText((Join-Path $src 'desinstalar.ps1'), [Text.Encoding]::UTF8)
Verifica 'desinstalador remove as duas regras novas' ($desinstTxt.Contains("'" + $rg[0].DisplayName + "'") -and $desinstTxt.Contains("'" + $rg[1].DisplayName + "'"))

# --- seguranca de terceiros (objetos simulados; Defender ignorado)
$fwSim = @([pscustomobject]@{ displayName = 'Windows Firewall' }, [pscustomobject]@{ displayName = 'Kaspersky Internet Security' })
$avSim = @([pscustomobject]@{ displayName = 'Windows Defender' }, [pscustomobject]@{ displayName = 'Kaspersky Internet Security' }, [pscustomobject]@{ displayName = 'Avast Free Antivirus' })
$sg = Get-SegurancaTerceiros -Firewalls $fwSim -Antivirus $avSim
Verifica 'terceiros: firewall de terceiros detectado, Windows Firewall ignorado' (($sg.Firewalls -join '|') -eq 'Kaspersky Internet Security')
Verifica 'terceiros: antivirus de terceiros listados, Defender ignorado' (($sg.Antivirus -join '|') -eq 'Kaspersky Internet Security|Avast Free Antivirus')
$sg2 = Get-SegurancaTerceiros -Firewalls @([pscustomobject]@{ displayName = 'Windows Firewall' }) -Antivirus @([pscustomobject]@{ displayName = 'Windows Defender' }, [pscustomobject]@{ displayName = 'Microsoft Defender Antivirus' })
Verifica 'terceiros: so Defender/Windows -> nada' ($sg2.Firewalls.Count -eq 0 -and $sg2.Antivirus.Count -eq 0)
$sg3 = Get-SegurancaTerceiros -Firewalls @() -Antivirus @()
Verifica 'terceiros: listas vazias nao quebram' ($sg3.Firewalls.Count -eq 0 -and $sg3.Antivirus.Count -eq 0)
Verifica 'aviso de firewall de terceiros (pt)' ((T 'i.fw_terceiro' 'Kaspersky') -eq 'Seu antivírus Kaspersky tem firewall próprio: libere o Sunshine nele se outro PC não conseguir conectar.')

# --- verificacao local de portas e log do Sunshine
$ouvinte = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
$ouvinte.Start()
try {
    $portaAberta = $ouvinte.LocalEndpoint.Port
    Verifica 'Test-PortaLocal: porta aberta -> true' (Test-PortaLocal -Porta $portaAberta)
    Verifica 'Wait-PortasLocais: porta aberta -> true' (Wait-PortasLocais -Portas @($portaAberta) -EsperaSeg 3)
} finally { $ouvinte.Stop() }
Verifica 'Test-PortaLocal: porta fechada -> false' (-not (Test-PortaLocal -Porta $portaAberta -TimeoutMs 800))
Verifica 'Wait-PortasLocais: porta fechada expira (false)' (-not (Wait-PortasLocais -Portas @($portaAberta) -EsperaSeg 1))
$tmpLog = [IO.Path]::GetTempFileName()
try {
    $lg = @(1..30 | ForEach-Object { "[t]: Info: linha $_" }) + @('[t]: Error: NvEnc: encoding format is not supported', '[t]: Warning: algo', '[t]: Info: fim')
    [IO.File]::WriteAllLines($tmpLog, [string[]]$lg)
    $rel = @(Get-LinhasLogSunshine -Arquivo $tmpLog -Max 5)
    Verifica 'log do Sunshine: devolve erros/avisos (nao as linhas Info)' ($rel.Count -eq 2 -and $rel[0] -like '*Error*' -and $rel[1] -like '*Warning*')
    [IO.File]::WriteAllLines($tmpLog, [string[]]@(1..30 | ForEach-Object { "[t]: Info: linha $_" }))
    $rel2 = @(Get-LinhasLogSunshine -Arquivo $tmpLog -Max 5)
    Verifica 'log do Sunshine: sem erros, devolve o final (5 linhas)' ($rel2.Count -eq 5 -and $rel2[4] -like '*linha 30')
} finally { Remove-Item $tmpLog -Force -ErrorAction SilentlyContinue }
Verifica 'log do Sunshine: arquivo ausente -> vazio' (@(Get-LinhasLogSunshine -Arquivo ($tmpLog + '.nao')).Count -eq 0)

# ---------------------------------------------------------------- 4. janelas em modo demo, 3 idiomas
Write-Host '[4] Janelas em modo -Demo (pt, en, es) + prints' -ForegroundColor Cyan
$tmpPrints = Join-Path ([IO.Path]::GetTempPath()) ('ar_prints_' + [guid]::NewGuid().ToString('N'))
$res = & (Join-Path $PSScriptRoot 'gerar-prints.ps1') -Saida $tmpPrints
foreach ($r in $res) { Verifica ("janela {0}/{1}" -f $r.Idioma, $r.Tela) ($r.Ok -and (Get-Item $r.Png).Length -gt 3000) $r.Saida }
Verifica 'foram 21 prints (7 telas x 3 idiomas)' (@($res).Count -eq 21)

# ---------------------------------------------------------------- 5. prints sem dados reais
Write-Host '[5] Prints sem dados reais' -ForegroundColor Cyan
# Dados reais lidos na hora (deste PC e dos PCs da rede Tailscale) - nada fica gravado no codigo.
$proibidos = @($env:COMPUTERNAME, $env:USERNAME)
try {
    $tsExe = Join-Path $env:ProgramFiles 'Tailscale\tailscale.exe'
    if (Test-Path $tsExe) {
        $st = (& $tsExe status --json 2>$null) -join "`n" | ConvertFrom-Json
        $nos = @($st.Self) + @($st.Peer.PSObject.Properties | ForEach-Object { $_.Value })
        foreach ($n in $nos) {
            if ($n.HostName) { $proibidos += $n.HostName }
            if ($n.DNSName)  { $proibidos += ($n.DNSName.TrimEnd('.') -split '\.')[0]; $proibidos += (($n.DNSName.TrimEnd('.') -split '\.') | Where-Object { $_ -like 'tail*' }) }
            $proibidos += @($n.TailscaleIPs | Where-Object { $_ -match '^\d+\.' })
        }
    }
} catch { }
$proibidos = @($proibidos | Where-Object { $_ } | Sort-Object -Unique)
$permitidosHost = @('escritorio', 'casa-sala', 'notebook')
$vazou = @()
foreach ($r in $res) {
    foreach ($t in $r.Textos) {
        foreach ($p in $proibidos) { if ($p -and $t -match [regex]::Escape($p)) { $vazou += ("{0}/{1}: contem '{2}'" -f $r.Idioma, $r.Tela, $p) } }
        foreach ($m in [regex]::Matches($t, '\b100\.\d+\.\d+\.\d+\b')) { if ($m.Value -notmatch '^100\.101\.102\.\d+$') { $vazou += ("{0}/{1}: IP {2}" -f $r.Idioma, $r.Tela, $m.Value) } }
    }
}
Verifica 'nenhum texto das janelas contem nome/usuario/IP reais' ($vazou.Count -eq 0) ($vazou -join '; ')
$conectarTxt = @($res | Where-Object { $_.Tela -eq 'conectar' -and $_.Idioma -eq 'pt' } | ForEach-Object { $_.Textos }) -join ' | '
Verifica 'Conectar mostra so PCs ficticios' ($conectarTxt -match 'escritorio' -and $conectarTxt -match 'casa-sala')
$parTxt = @($res | Where-Object { $_.Tela -eq 'parear-celular' -and $_.Idioma -eq 'pt' } | ForEach-Object { $_.Textos }) -join ' | '
Verifica 'Parear celular mostra so o PC/IP ficticio (escritorio, 100.101.102.103)' ($parTxt -match 'escritorio' -and $parTxt -match '100\.101\.102\.103')
# varredura do repositorio (codigo, docs, readmes) por dados reais
$repoVazou = @()
foreach ($f in Get-ChildItem $raiz -Recurse -File -Include *.ps1, *.md, *.bat, *.vbs, *.yml, *.txt -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch '\\(\.git|dist)\\' -and $_.Name -ne 'testes.ps1' }) {
    $c = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
    foreach ($p in $proibidos) { if ($c -match ('(?<![\w.])' + [regex]::Escape($p) + '(?![\w])')) { $repoVazou += ($f.Name + ': ' + $p) } }
}
Verifica 'repositorio (codigo/docs) sem os dados reais conhecidos' ($repoVazou.Count -eq 0) ($repoVazou -join '; ')
Remove-Item $tmpPrints -Recurse -Force -ErrorAction SilentlyContinue

# ---------------------------------------------------------------- 6. build (opcional)
if ($ComBuild) {
    Write-Host '[6] build.ps1 e extracao do .exe' -ForegroundColor Cyan
    & (Join-Path $raiz 'build.ps1') | Out-Host
    $exe = Join-Path $raiz 'dist\AcessoRemoto-Setup.exe'
    Verifica 'dist\AcessoRemoto-Setup.exe gerado' (Test-Path $exe)
    $ext = Join-Path ([IO.Path]::GetTempPath()) ('ar_ext_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $ext | Out-Null
    $p = Start-Process -FilePath $exe -ArgumentList "/T:`"$ext`" /C /Q" -Wait -PassThru
    $dentro = @(Get-ChildItem $ext -File | ForEach-Object Name | Sort-Object)
    $esperado = @(Get-ChildItem $src -File | ForEach-Object Name | Sort-Object)
    Write-Host ("  arquivos extraidos: " + ($dentro -join ', '))
    Verifica 'o exe contem exatamente os arquivos de src\' (($dentro -join '|') -eq ($esperado -join '|')) (($esperado | Where-Object { $dentro -notcontains $_ }) -join ',')
    Remove-Item $ext -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ("Resultado: {0} passaram, {1} falharam." -f $Script:Passou, $Script:Falhou) -ForegroundColor $(if ($Script:Falhou) { 'Red' } else { 'Green' })
if ($Script:Falhou) { exit 1 }
