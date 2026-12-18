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
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
function Pedir-Senha($hostAlvo) {
  $f = New-Object System.Windows.Forms.Form
  $f.Text = 'Enviar PIN - 3/3'; $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'
  $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.TopMost = $true; $f.ClientSize = New-Object Drawing.Size(400, 190)
  $f.Font = New-Object Drawing.Font('Segoe UI', 10)
  $l = New-Object System.Windows.Forms.Label; $l.Text = "Senha de acesso do PC $hostAlvo"; $l.SetBounds(16, 12, 368, 24)
  $ts = New-Object System.Windows.Forms.TextBox; $ts.UseSystemPasswordChar = $true; $ts.SetBounds(16, 40, 368, 26)
  $cb = New-Object System.Windows.Forms.CheckBox; $cb.Text = 'Usar outro usuario (hosts antigos)'; $cb.SetBounds(16, 74, 368, 24)
  $tu = New-Object System.Windows.Forms.TextBox; $tu.Text = 'acesso'; $tu.SetBounds(16, 102, 368, 26); $tu.Visible = $false
  $cb.Add_CheckedChanged({ $tu.Visible = $cb.Checked }.GetNewClosure())
  $ok = New-Object System.Windows.Forms.Button; $ok.Text = 'Enviar'; $ok.SetBounds(212, 144, 84, 32); $ok.DialogResult = 'OK'
  $ca = New-Object System.Windows.Forms.Button; $ca.Text = 'Cancelar'; $ca.SetBounds(304, 144, 84, 32); $ca.DialogResult = 'Cancel'
  $f.Controls.AddRange(@($l, $ts, $cb, $tu, $ok, $ca)); $f.AcceptButton = $ok; $f.CancelButton = $ca
  $f.Add_Shown({ $ts.Focus() | Out-Null }.GetNewClosure())
  $d = $f.ShowDialog(); $r = $null
  if ($d -eq 'OK' -and $ts.Text -and $tu.Text) { $r = @{ Usuario = $tu.Text.Trim(); Senha = $ts.Text } }
  $f.Dispose(); return $r
}
$cred = Pedir-Senha $hostAlvo
if (-not $cred) { exit }
$par = $cred.Usuario + ':' + $cred.Senha
$h = @{ Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($par)) }
$u = "https://${hostAlvo}:47990/api/pin"
try { $lista = Invoke-RestMethod -Uri $u -Method Get -Headers $h -TimeoutSec 15 }
catch {
  $cod = 0; try { $cod = [int]$_.Exception.Response.StatusCode } catch { }
  if ($cod -eq 401) { Sair 'Senha de acesso incorreta.' }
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