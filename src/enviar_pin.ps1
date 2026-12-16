# Envia o PIN do Moonlight para o Sunshine de outro PC (contorna o erro CSRF do painel).
Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type @"
using System.Net; using System.Security.Cryptography.X509Certificates;
public class ArTrustAll : ICertificatePolicy { public bool CheckValidationResult(ServicePoint s, X509Certificate c, WebRequest r, int p) { return true; } }
"@
[Net.ServicePointManager]::CertificatePolicy = New-Object ArTrustAll
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Sair($m) { [void][Microsoft.VisualBasic.Interaction]::MsgBox($m, 'OkOnly', 'Enviar PIN'); exit }

$hostAlvo = [Microsoft.VisualBasic.Interaction]::InputBox("Nome ou IP Tailscale do PC que voce quer controlar (ex.: desktop-3k4fa4r ou 100.x.x.x):", 'Enviar PIN - 1/3', '')
if (-not $hostAlvo) { exit }
$pin = [Microsoft.VisualBasic.Interaction]::InputBox("PIN de 4 digitos que o Moonlight esta mostrando (deixe a janela do Moonlight aberta):", 'Enviar PIN - 2/3', '')
if ($pin -notmatch '^\d{4}$') { Sair 'O PIN precisa ter 4 digitos.' }
$cred = Get-Credential -Message "Enviar PIN - 3/3: usuario e senha do Sunshine do PC $hostAlvo"
if (-not $cred) { exit }
$par = $cred.UserName + ':' + $cred.GetNetworkCredential().Password
$h = @{ Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($par)) }
$u = "https://${hostAlvo}:47990/api/pin"
try { $lista = Invoke-RestMethod -Uri $u -Method Get -Headers $h -TimeoutSec 15 }
catch {
  $cod = 0; try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
  if ($cod -eq 401) { Sair 'Usuario ou senha do Sunshine incorretos.' }
  Sair ("Nao consegui falar com o Sunshine de $hostAlvo.`n" + $_.Exception.Message)
}
$body = @{ pin = $pin; name = $env:COMPUTERNAME }
if ($lista.PSObject.Properties.Name -contains 'pairings') {
  $p = @($lista.pairings)
  if ($p.Count -eq 0) { Sair "Nenhum pedido de pareamento esperando em $hostAlvo.`nClique no PC no Moonlight para ele mostrar o PIN e rode de novo." }
  $meus = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object IPAddress)
  $alvo = $p | Where-Object { $meus -contains $_.address } | Select-Object -Last 1
  if (-not $alvo) { $alvo = $p | Select-Object -Last 1 }
  $body['pairing_id'] = $alvo.id
}
try { $r = Invoke-RestMethod -Uri $u -Method Post -Headers $h -ContentType 'application/json' -Body ($body | ConvertTo-Json -Compress) -TimeoutSec 15 }
catch { Sair ("O Sunshine recusou: " + $_.Exception.Message + " " + $_.ErrorDetails.Message) }
if ($r.status -eq $true) { Sair 'PIN enviado! O Moonlight deve fechar o aviso e liberar o PC.' } else { Sair 'O Sunshine recusou o PIN. Confira os 4 digitos e tente de novo.' }