# Instala o Meu PC Casa ao lado de um RustDesk oficial, sem mexer nele.
# Só copia arquivos e cria um serviço. Não instala driver, impressora nem regra de firewall.
#Requires -RunAsAdministrator
param([string]$CodigoServidor, [string]$Registro)
$ErrorActionPreference = 'Stop'
$nome = 'Meu PC Casa'
$destino = Join-Path $env:ProgramFiles $nome
$exe = Join-Path $destino "$nome.exe"
$chave = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$nome"

function Write-Passo($texto) {
    $linha = "$(Get-Date -Format HH:mm:ss) $texto"
    Write-Host $linha
    if ($Registro) { Add-Content -LiteralPath $Registro -Value $linha -Encoding utf8 }
}
function Get-Oficial {
    Get-CimInstance Win32_Service -Filter "Name='RustDesk'" | Select-Object -Property State, ProcessId, PathName
}
function Read-Codigo($codigo) {
    $letras = $codigo.Trim().ToCharArray(); [Array]::Reverse($letras)
    $texto = (-join $letras).Replace('-', '+').Replace('_', '/').TrimEnd('=')
    $texto += '=' * ((4 - $texto.Length % 4) % 4)
    [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($texto)) | ConvertFrom-Json
}
# O .exe é um programa de janela: sem "| Out-String", o PowerShell não espera a resposta.
function Get-Opcao($opcao) { (& $exe --option $opcao | Out-String).Trim() }

try {
    if ($PSScriptRoot -eq $destino) { throw 'Abra o instalador na pasta que veio da compilação, e não na pasta instalada.' }
    $servidor = if ($CodigoServidor) { Read-Codigo $CodigoServidor }
    if ($servidor -and (-not $servidor.host -or -not $servidor.key)) { throw 'O código do servidor está incompleto.' }
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot "$nome.exe"))) { throw "Falta o arquivo $nome.exe nesta pasta." }
    $antes = Get-Oficial

    if (Get-Service -Name $nome -ErrorAction SilentlyContinue) {
        Write-Passo 'Parando a versão anterior.'
        Stop-Service -Name $nome -Force
        (Get-Service -Name $nome).WaitForStatus('Stopped', '00:00:30')
    }
    # Só encerra processos que rodam da pasta do próprio Meu PC Casa.
    Get-Process -Name $nome -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $exe } | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1

    Write-Passo 'Copiando os arquivos.'
    New-Item -ItemType Directory -Force -Path $destino | Out-Null
    Get-ChildItem -LiteralPath $PSScriptRoot | Where-Object { $_.Name -ne 'instalar.ps1' } |
        Copy-Item -Destination $destino -Recurse -Force

    if (-not (Get-Service -Name $nome -ErrorAction SilentlyContinue)) {
        New-Service -Name $nome -DisplayName $nome -StartupType Automatic `
            -Description 'Recebe o acesso remoto do app Meu PC.' `
            -BinaryPathName "`"$exe`" --service" | Out-Null
    }
    # Se o serviço cair, o Windows o liga de novo depois de 5 segundos.
    & "$env:SystemRoot\System32\sc.exe" failure $nome reset= 86400 actions= restart/5000/restart/5000/restart/5000 | Out-Null

    New-Item -Path $chave -Force | Out-Null
    # Pede a permissão de administrador, que o botão "Desinstalar" do Windows não pede sozinho.
    $desinstalar = 'powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList ' +
        "'-NoProfile -ExecutionPolicy Bypass -File \`"$destino\desinstalar.ps1\`"'`""
    foreach ($item in @{ DisplayName = $nome; Publisher = 'Meu PC (versão modificada do RustDesk)'
            InstallLocation = $destino; DisplayIcon = $exe; UninstallString = $desinstalar }.GetEnumerator()) {
        Set-ItemProperty -Path $chave -Name $item.Key -Value $item.Value
    }
    $atalho = (New-Object -ComObject WScript.Shell).CreateShortcut("$env:ProgramData\Microsoft\Windows\Start Menu\Programs\$nome.lnk")
    $atalho.TargetPath = $exe; $atalho.WorkingDirectory = $destino; $atalho.Save()

    Write-Passo 'Ligando o serviço.'
    Start-Service -Name $nome
    Start-Sleep -Seconds 6

    if ($servidor) {
        # A chave vai antes do endereço: assim o app nunca se registra sem ela.
        & $exe --option key $servidor.key | Out-Null
        & $exe --option custom-rendezvous-server $servidor.host | Out-Null
        if ((Get-Opcao 'key') -ne $servidor.key -or (Get-Opcao 'custom-rendezvous-server') -ne $servidor.host) {
            throw 'O servidor não ficou gravado.'
        }
        Write-Passo 'Servidor próprio gravado.'
    }

    $depois = Get-Oficial
    if ($antes -and ($antes.ProcessId -ne $depois.ProcessId -or $depois.State -ne $antes.State)) {
        throw 'O serviço do RustDesk oficial mudou durante a instalação.'
    }
    if ((Get-Service -Name $nome).Status -ne 'Running') { throw 'O serviço do Meu PC Casa não ligou.' }
    Write-Passo 'PRONTO: Meu PC Casa ligado; RustDesk oficial sem mudança.'
}
catch {
    Write-Passo "FALHOU: $($_.Exception.Message)"
    # Não deixa parada uma versão que já estava instalada.
    if (Get-Service -Name $nome -ErrorAction SilentlyContinue) {
        Start-Service -Name $nome -ErrorAction SilentlyContinue
    }
    exit 1
}
