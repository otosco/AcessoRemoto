param([string]$Idioma = '')
# Envia o PIN do Moonlight para o Sunshine de outro PC (contorna o erro CSRF do painel).
. (Join-Path $PSScriptRoot 'idioma.ps1')
Set-Idioma $Idioma
Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type @"
using System.Net; using System.Security.Cryptography.X509Certificates;
public class ArTrustAll : ICertificatePolicy { public bool CheckValidationResult(ServicePoint s, X509Certificate c, WebRequest r, int p) { return true; } }
"@
[Net.ServicePointManager]::CertificatePolicy = New-Object ArTrustAll
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Sair($m) { [void][Microsoft.VisualBasic.Interaction]::MsgBox($m, 'OkOnly', (T 'p.titulo')); exit }

$hostAlvo = [Microsoft.VisualBasic.Interaction]::InputBox((T 'p.pergunta_host'), ((T 'p.titulo') + ' - 1/3'), '')
if (-not $hostAlvo) { exit }
$pin = [Microsoft.VisualBasic.Interaction]::InputBox((T 'p.pergunta_pin'), ((T 'p.titulo') + ' - 2/3'), '')
if ($pin -notmatch '^\d{4}$') { Sair (T 'p.pin_invalido') }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
function Pedir-Senha($hostAlvo) {
  $f = New-Object System.Windows.Forms.Form
  $f.Text = ((T 'p.titulo') + ' - 3/3'); $f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedDialog'
  $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.TopMost = $true; $f.ClientSize = New-Object Drawing.Size(400, 190)
  $f.Font = New-Object Drawing.Font('Segoe UI', 10)
  $l = New-Object System.Windows.Forms.Label; $l.Text = (T 'p.senha_do_pc' $hostAlvo); $l.SetBounds(16, 12, 368, 24)
  $ts = New-Object System.Windows.Forms.TextBox; $ts.UseSystemPasswordChar = $true; $ts.SetBounds(16, 40, 368, 26)
  $cb = New-Object System.Windows.Forms.CheckBox; $cb.Text = (T 'p.outro_usuario'); $cb.SetBounds(16, 74, 368, 24)
  $tu = New-Object System.Windows.Forms.TextBox; $tu.Text = 'acesso'; $tu.SetBounds(16, 102, 368, 26); $tu.Visible = $false
  $cb.Add_CheckedChanged({ $tu.Visible = $cb.Checked }.GetNewClosure())
  $ok = New-Object System.Windows.Forms.Button; $ok.Text = (T 'p.enviar'); $ok.SetBounds(212, 144, 84, 32); $ok.DialogResult = 'OK'
  $ca = New-Object System.Windows.Forms.Button; $ca.Text = (T 'g.cancelar'); $ca.SetBounds(304, 144, 84, 32); $ca.DialogResult = 'Cancel'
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
  if ($cod -eq 401) { Sair (T 'p.senha_incorreta') }
  Sair ((T 'p.sem_contato' $hostAlvo) + "`n" + $_.Exception.Message)
}
$body = @{ pin = $pin; name = $env:COMPUTERNAME }
if ($lista.PSObject.Properties.Name -contains 'pairings') {
  $p = @($lista.pairings)
  if ($p.Count -eq 0) { Sair (T 'p.nenhum_pedido' $hostAlvo) }
  $meus = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object IPAddress)
  $alvo = $p | Where-Object { $meus -contains $_.address } | Select-Object -Last 1
  if (-not $alvo) { $alvo = $p | Select-Object -Last 1 }
  $body['pairing_id'] = $alvo.id
}
try { $r = Invoke-RestMethod -Uri $u -Method Post -Headers $h -ContentType 'application/json' -Body ($body | ConvertTo-Json -Compress) -TimeoutSec 15 }
catch { Sair ((T 'p.recusou') + ' ' + $_.Exception.Message + ' ' + $_.ErrorDetails.Message) }
if ($r.status -eq $true) { Sair (T 'p.enviado') } else { Sair (T 'p.recusou_pin') }
