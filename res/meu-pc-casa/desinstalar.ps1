# Remove só o Meu PC Casa. Não mexe em nenhum outro programa.
# As configurações (senha e código do celular) ficam, a menos que -ApagarConfiguracoes seja usado.
#Requires -RunAsAdministrator
param([switch]$ApagarConfiguracoes)
$nome = 'Meu PC Casa'
$destino = Join-Path $env:ProgramFiles $nome
$exe = Join-Path $destino "$nome.exe"
Set-Location $env:SystemRoot

if (Get-Service -Name $nome -ErrorAction SilentlyContinue) {
    Stop-Service -Name $nome -Force -ErrorAction SilentlyContinue
    & "$env:SystemRoot\System32\sc.exe" delete $nome | Out-Null
}
Get-Process -Name $nome -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -eq $exe } | Stop-Process -Force
Start-Sleep -Seconds 2
Remove-Item -LiteralPath "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\$nome.lnk" -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$nome" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $destino -Recurse -Force -ErrorAction SilentlyContinue
if ($ApagarConfiguracoes) {
    foreach ($base in "$env:SystemRoot\ServiceProfiles\LocalService\AppData\Roaming", $env:APPDATA) {
        Remove-Item -LiteralPath (Join-Path $base $nome) -Recurse -Force -ErrorAction SilentlyContinue
    }
}
if (Test-Path -LiteralPath $destino) { Write-Host "Alguns arquivos ficaram em $destino. Reinicie e apague a pasta." }
else { Write-Host 'Meu PC Casa removido.' }
