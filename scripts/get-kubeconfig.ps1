<#
.SYNOPSIS
    Laboratory 8 — Trae el kubeconfig de machine-a a Windows.

.DESCRIPTION
    k3s escribe su kubeconfig en /etc/rancher/k3s/k3s.yaml apuntando a
    127.0.0.1, que solo sirve dentro del nodo. Este script lo copia por SSH y
    reescribe el endpoint a la IP alcanzable desde Windows.

    Asi se puede operar todo el laboratorio con el kubectl que ya esta
    instalado en Windows, en vez de ir con 'sudo kubectl' dentro de la VM. Para
    capturar evidencia es mucho mas comodo: la salida queda directamente en el
    repositorio.

    Requiere que el server se haya instalado con --tls-san <IP>; si no, kubectl
    rechaza el certificado. 10-install-server.sh y 20-join-tailnet.sh ya lo hacen.

.EXAMPLE
    .\get-kubeconfig.ps1 -SshUser lab8 -IdentityFile "$HOME\.ssh\lab8_ed25519"
    .\get-kubeconfig.ps1 -SshUser lab8 -ServerIp 100.101.102.103     # fase 2
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$SshUser,
    [string]$ServerIp = "192.168.56.10",
    [int]$SshPort = 22,
    [string]$IdentityFile,
    [string]$OutFile
)

$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $PSScriptRoot
if (-not $OutFile) { $OutFile = Join-Path $RepoRoot ".kube\config" }

if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
    throw "No se encontro el cliente SSH de Windows. Instalalo con: Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0"
}

Write-Host "`n=== Trayendo kubeconfig de ${SshUser}@${ServerIp} ===" -ForegroundColor Cyan

# 'sudo cat' porque el fichero pertenece a root aun con --write-kubeconfig-mode 644
# en algunas rutas de instalacion.
$sshArgs = @("-o", "StrictHostKeyChecking=accept-new", "-p", "$SshPort")
if ($IdentityFile) { $sshArgs += @("-i", $IdentityFile, "-o", "IdentitiesOnly=yes") }
$sshArgs += @("${SshUser}@${ServerIp}", "sudo cat /etc/rancher/k3s/k3s.yaml")

$old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
try { $raw = & ssh @sshArgs; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $old }
$LASTEXITCODE = $code
if ($LASTEXITCODE -ne 0 -or -not $raw) { throw "No se pudo leer el kubeconfig por SSH" }

$text = ($raw -join "`n")
$text = $text -replace '127\.0\.0\.1', $ServerIp
# Renombrar el contexto a 'lab8'. Se ancla a lineas de clave concretas a
# proposito: un -replace global de 'default' podria tocar los datos base64
# de los certificados (el alfabeto base64 contiene esas letras) y corromper
# el fichero.
$text = $text -replace '(?m)^(\s*-?\s*(?:name|cluster|user|current-context):\s*)default\s*$', '${1}lab8'

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $OutFile) | Out-Null

# El kubectl.exe que distribuye Docker Desktop abre %USERPROFILE%\.kube\config
# ANTES de procesar --kubeconfig / $env:KUBECONFIG, y aborta si ese directorio
# no existe ("error: open ...\.kube\config: The system cannot find the path
# specified"), aunque el kubeconfig que le pasas sea perfectamente valido.
# Crear el directorio vacio basta; no se escribe nada dentro.
New-Item -ItemType Directory -Force -Path (Join-Path $HOME ".kube") | Out-Null
Set-Content -Path $OutFile -Value $text -Encoding utf8 -NoNewline

Write-Host "Guardado en: $OutFile" -ForegroundColor Green

$env:KUBECONFIG = $OutFile
Write-Host "`nProbando la conexion..." -ForegroundColor Cyan
kubectl get nodes -o wide

Write-Host @"

Para usarlo en ESTA sesion de PowerShell:
    `$env:KUBECONFIG = "$OutFile"

Para dejarlo fijo en tu usuario:
    [Environment]::SetEnvironmentVariable("KUBECONFIG", "$OutFile", "User")
"@ -ForegroundColor Yellow
