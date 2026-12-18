#requires -Version 5.1
<#
  Gera os prints do README (docs\img\<idioma>\*.png) a partir das janelas REAIS dos scripts,
  em modo -Demo (dados ficticios, nada e instalado/removido). Nao toca no sistema.
#>
param(
    [string]$Saida = (Join-Path (Split-Path -Parent $PSScriptRoot) 'docs\img'),
    [string[]]$Idiomas = @('pt', 'en', 'es')
)
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'src'
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

$telas = @(
    @{ Nome = 'conectar';             Script = 'conectar.ps1';    Args = @('-Demo') },
    @{ Nome = 'parear-celular';       Script = 'conectar.ps1';    Args = @('-Demo', 'parear') },
    @{ Nome = 'instalador-opcoes';    Script = 'instalar.ps1';    Args = @('-Demo', 'opcoes') },
    @{ Nome = 'instalador-progresso'; Script = 'instalar.ps1';    Args = @('-Demo', 'progresso') },
    @{ Nome = 'instalador-final';     Script = 'instalar.ps1';    Args = @('-Demo', 'final') },
    @{ Nome = 'senha';                Script = 'instalar.ps1';    Args = @('-Demo', 'senha') },
    @{ Nome = 'desinstalador';        Script = 'desinstalar.ps1'; Args = @('-Demo') }
)
$resultados = @()
foreach ($l in $Idiomas) {
    foreach ($t in $telas) {
        $png = Join-Path $Saida (Join-Path $l ($t.Nome + '.png'))
        $a = @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $src $t.Script)) + $t.Args + @('-Captura', $png, '-Idioma', $l)
        $out = & $ps @a 2>&1
        $ok = (Test-Path $png) -and (($out | Out-String) -match 'OK: ')
        $resultados += [pscustomobject]@{ Idioma = $l; Tela = $t.Nome; Ok = $ok; Png = $png; Textos = @($out | Where-Object { "$_" -like 'TXT: *' } | ForEach-Object { "$_".Substring(5) }); Saida = ($out | Out-String) }
    }
}
$resultados
