$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot
$lista = Join-Path $PSScriptRoot 'bloatware.txt'
$log = Join-Path $PSScriptRoot ("debloat-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))
$protegidos = '^(android|com\.android\.(systemui|settings|phone|vending)|com\.android\.providers\..*|com\.google\.android\.(gms|gsf)|.*(packageinstaller|permissioncontroller|webview).*)$'

function Sim($p) { (Read-Host "$p (s/N)") -eq 's' }
function Fim($m) { Write-Host $m -ForegroundColor Yellow; Read-Host 'Enter para sair'; exit }
function Sh { (& adb shell @args 2>&1 | Out-String).Trim() }
function Pacotes { (Sh pm list packages @args) -split "`r?`n" | ForEach-Object { $_ -replace '^package:', '' } | Sort-Object }
function AtualizarPath {
  $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
}

# 1) ADB
$winget = Get-Command winget -ErrorAction SilentlyContinue
if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
  if (-not $winget) {
    if (Sim 'ADB e winget ausentes. Abrir a página oficial do Platform Tools?') {
      Start-Process 'https://developer.android.com/tools/releases/platform-tools' }
    Fim 'Instale o ADB, adicione-o ao PATH e abra o programa de novo.'
  }
  if (-not (Sim 'ADB não encontrado. Instalar agora?')) { Fim 'Sem o ADB não é possível continuar.' }
  winget install --id Google.PlatformTools -e
  AtualizarPath
  if (-not (Get-Command adb -ErrorAction SilentlyContinue)) { Fim 'Feche e abra o programa novamente.' }
} elseif ($winget -and (Sim 'Procurar atualização do ADB?')) {
  winget upgrade --id Google.PlatformTools -e
}

# 2) Driver USB da Samsung
$chaves = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
          'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
$driver = Get-ItemProperty $chaves -ErrorAction SilentlyContinue |
          Where-Object { $_.DisplayName -match 'Samsung.*USB.*Driver' }
if ($driver) { Write-Host "Driver Samsung encontrado: $($driver[0].DisplayName)" }
elseif (Sim 'Driver USB da Samsung não detectado. Abrir a página oficial para baixar?') {
  Start-Process 'https://developer.samsung.com/android-usb-driver'
  Read-Host 'Instale o driver, reconecte o celular e tecle Enter'
}

# 3) Aparelho
while ((& adb get-state 2>$null) -ne 'device') {
  Write-Host 'Conecte um único aparelho, ative a Depuração USB e toque em Permitir.'
  & adb devices
  if (-not (Sim 'Tentar novamente?')) { exit }
}
$sdk = [int](Sh getprop ro.build.version.sdk)
Write-Host "$(Sh getprop ro.product.model) - Android $(Sh getprop ro.build.version.release)"
if ($sdk -lt 26) { Write-Host 'AVISO: abaixo do Android 8, apps removidos podem não voltar.' -ForegroundColor Red }

function Executar($acao) {
  if (-not (Test-Path $lista)) { Write-Host 'Crie o arquivo bloatware.txt nesta pasta.'; return }
  $alvos = Get-Content $lista | ForEach-Object { ($_ -replace '#.*').Trim() } |
           Where-Object { $_ -match '^[A-Za-z0-9_.]+$' }
  if (-not $alvos) { Write-Host 'A lista está vazia.'; return }
  $alvos | Write-Host
  if ($acao -eq 'remover' -and $sdk -lt 26) {
    switch (Read-Host '[d]esativar, [r]emover mesmo assim ou [c]ancelar?') {
      'd' { $acao = 'desativar' } 'r' { } default { return } }
  }
  if (-not (Sim "Confirmar '$acao' nesses pacotes?")) { return }
  $existentes = Pacotes -u
  $usuario = Pacotes -3
  foreach ($p in $alvos) {
    if ($acao -ne 'restaurar' -and $p -match $protegidos) { $r = 'PROTEGIDO' }
    elseif ($existentes -notcontains $p) { $r = 'AUSENTE' }
    elseif ($acao -eq 'desativar') { $r = Sh pm disable-user --user 0 $p }
    elseif ($acao -eq 'restaurar') { $null = Sh cmd package install-existing $p; $r = Sh pm enable $p }
    else {
      $cmd = 'uninstall'
      if ($usuario -contains $p) {
        switch (Read-Host "$p não poderá ser restaurado: [d]esativar, [r]emover ou [p]ular?") {
          'd' { $cmd = 'disable-user' } 'r' { } default { $cmd = $null } }
      }
      if ($cmd) { $r = Sh pm $cmd --user 0 $p } else { $r = 'PULADO' }
    }
    "$p -> $r" | Tee-Object -FilePath $log -Append | Write-Host
  }
}

do {
  Write-Host "`n1-Listar  2-Desativar  3-Restaurar  4-Remover  0-Sair"
  $op = Read-Host 'Opção'
  switch ($op) {
    '1' { Pacotes -s | Set-Content apps-sistema.txt; Pacotes -3 | Set-Content apps-usuario.txt
          Write-Host 'Gerados apps-sistema.txt e apps-usuario.txt' }
    '2' { Executar 'desativar' }
    '3' { Executar 'restaurar' }
    '4' { Executar 'remover' }
  }
} while ($op -ne '0')
