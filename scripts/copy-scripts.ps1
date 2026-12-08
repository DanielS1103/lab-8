<#
.SYNOPSIS
    Laboratory 8 — Copia los scripts .sh a una VM por SSH.

.EXAMPLE
    .\copy-scripts.ps1 -SshUser lab8 -TargetIp 192.168.56.10 -IdentityFile "$HOME\.ssh\lab8_ed25519"
    .\copy-scripts.ps1 -SshUser azureuser -TargetIp 20.1.2.3
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$SshUser,
    [Parameter(Mandatory = $true)][string]$TargetIp,
    [string]$RemoteDir = "~/lab8",
    [string]$IdentityFile
)

$ErrorActionPreference = "Stop"

if (-not (Get-Command scp -ErrorAction SilentlyContinue)) {
    throw "No se encontro scp. Instala el cliente OpenSSH de Windows."
}

Write-Host "`n=== Copiando scripts a ${SshUser}@${TargetIp}:${RemoteDir} ===" -ForegroundColor Cyan

$common = @("-o", "StrictHostKeyChecking=accept-new")
if ($IdentityFile) { $common += @("-i", $IdentityFile, "-o", "IdentitiesOnly=yes") }

& ssh @common "${SshUser}@${TargetIp}" "mkdir -p ${RemoteDir}"
if ($LASTEXITCODE -ne 0) { throw "No se pudo crear $RemoteDir en el destino" }

Get-ChildItem -Path $PSScriptRoot -Filter *.sh | ForEach-Object {
    Write-Host "  -> $($_.Name)"
    & scp @common $_.FullName "${SshUser}@${TargetIp}:${RemoteDir}/"
    if ($LASTEXITCODE -ne 0) { throw "scp fallo para $($_.Name)" }
}

# Los ficheros creados en Windows pueden llevar CRLF; bash falla con un
# desconcertante "bad interpreter: /usr/bin/env bash^M". Se normalizan en destino.
& ssh @common "${SshUser}@${TargetIp}" "cd ${RemoteDir} && sed -i 's/\r$//' *.sh && chmod +x *.sh && ls -la"

Write-Host "`nListo. Conectate con:  ssh ${SshUser}@${TargetIp}" -ForegroundColor Green
