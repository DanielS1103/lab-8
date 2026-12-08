<#
.SYNOPSIS
    Laboratory 8 — §4.3  Construye y publica la imagen del componente.

.DESCRIPTION
    Construye reliability-component para MULTIPLES ARQUITECTURAS con docker
    buildx y la publica en Docker Hub.

    Por que multi-arquitectura: los nodos del cluster son heterogeneos. Las VMs
    locales son x86_64, pero la VM de la nube podria ser ARM (Ampere, Graviton,
    Azure Dpsv5...). Una imagen amd64 pura fallaria en un nodo ARM con
    "exec format error", y el sintoma -pods en CrashLoopBackOff solo en un
    nodo- es confuso de diagnosticar. Un manifest list multi-arch hace que el
    problema no exista: containerd elige la variante correcta por nodo.

    Al terminar sustituye el marcador DOCKERHUB_USER en k8s/*.yaml por el
    usuario real, que es el error numero uno al seguir el enunciado.

.EXAMPLE
    .\build-and-push.ps1 -DockerUser mi-usuario
#>
[CmdletBinding()]
param(
    [string]$DockerUser,
    [string]$Tag       = "v1",
    [string]$Platforms = "linux/amd64,linux/arm64",
    [switch]$SkipManifestUpdate
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "_docker-common.ps1")

$RepoRoot    = Split-Path -Parent $PSScriptRoot
$ContextDir  = Join-Path $RepoRoot "reliability-component"

Write-Host "`n=== Laboratory 8 — build & push ===" -ForegroundColor Cyan
Write-Host "  contexto : $ContextDir"
Write-Host "  plataf.  : $Platforms"

# --------------------------------------------------------- daemon de Docker --
Write-Host "`n[1/4] Comprobando el daemon de Docker" -ForegroundColor Cyan
Assert-DockerRunning

# ------------------------------------------------------------------- login ---
Write-Host "`n[2/4] Sesion en Docker Hub" -ForegroundColor Cyan
$sessionUser = Get-DockerHubUser
if (-not $sessionUser) {
    Write-Host "  No hay sesion. Ejecutando 'docker login'..." -ForegroundColor Yellow
    Write-Host "  (si todavia no tienes cuenta, creala en https://hub.docker.com)" -ForegroundColor DarkGray
    Invoke-Docker login
    $sessionUser = Get-DockerHubUser
} else {
    Write-Host "  sesion activa como '$sessionUser'" -ForegroundColor Green
}

if (-not $DockerUser) { $DockerUser = $sessionUser }
if (-not $DockerUser) {
    throw "No se pudo determinar el usuario de Docker Hub. Pasalo a mano: -DockerUser <tu-usuario>"
}

# Si el usuario indicado no es el de la sesion, avisar ANTES de construir. El
# push fallaria con 'denied: requested access to the resource is denied', un
# mensaje que no menciona el desajuste y que llega varios minutos despues.
if ($sessionUser -and $DockerUser -ne $sessionUser) {
    Write-Host "  AVISO: -DockerUser '$DockerUser' no coincide con la sesion '$sessionUser'." -ForegroundColor Yellow
    Write-Host "         El push fallara salvo que tengas permiso sobre ese espacio de nombres." -ForegroundColor Yellow
}

$ImageBase = "$DockerUser/reliability-component"
Write-Host "  imagen   : ${ImageBase}:$Tag  (+ :latest)" -ForegroundColor Green

# ------------------------------------------------------------ builder buildx -
Write-Host "`n[3/4] Builder de buildx" -ForegroundColor Cyan
# El builder 'docker' por defecto no sabe hacer manifest lists multi-arch;
# hace falta un builder con el driver docker-container y emulacion QEMU.
# Sin redirigir stderr: en PowerShell 5.1 el redirect de un ejecutable nativo
# genera un NativeCommandError que, con ErrorActionPreference Stop, aborta.
$builders = docker buildx ls | Out-String
if ($builders -notmatch 'lab8builder') {
    Write-Host "  creando builder 'lab8builder'..."
    # SIN --bootstrap a proposito. Esa opcion arranca el contenedor de BuildKit
    # y espera a que responda, pero con un limite de espera propio que en una
    # maquina cargada se agota mientras el contenedor todavia se esta creando:
    # falla con 'failed to list workers ... buildkitd.sock: no such file or
    # directory' aunque el builder acabe quedando perfectamente sano segundos
    # despues. Sin --bootstrap, es el propio 'buildx build' quien lo arranca, y
    # ese si espera lo que haga falta.
    Invoke-Docker buildx create --name lab8builder --driver docker-container
} else {
    Write-Host "  'lab8builder' ya existe" -ForegroundColor Green
}
# Se pasa --builder en el propio build en vez de "docker buildx use": ese comando
# cambiaria el builder POR DEFECTO del usuario de forma permanente, y despues
# cualquier "docker build" suyo dejaria la imagen solo en la cache en vez de
# cargarla en el daemon.

# -------------------------------------------------------------- build + push -
Write-Host "`n[4/4] Construyendo y publicando" -ForegroundColor Cyan
Invoke-Docker buildx build --builder lab8builder `
    --platform $Platforms `
    --tag "${ImageBase}:$Tag" `
    --tag "${ImageBase}:latest" `
    --push `
    $ContextDir

Write-Host "`nImagen publicada." -ForegroundColor Green
Write-Host "Verificacion del manifest list:" -ForegroundColor DarkGray
Invoke-Docker buildx imagetools inspect "${ImageBase}:$Tag"

# ------------------------------------------- sustitucion en los manifiestos --
if (-not $SkipManifestUpdate) {
    Write-Host "`n=== Actualizando k8s/*.yaml ===" -ForegroundColor Cyan
    # Se reescriben las lineas 'image:' e 'imagePullPolicy:' por regex en vez de
    # sustituir el literal DOCKERHUB_USER. Asi este script y export-image.ps1
    # (la via sin registro) son intercambiables: se puede pasar de una a otra
    # las veces que haga falta, y el ultimo que se ejecute manda.
    $dep = Join-Path $RepoRoot "k8s/component-deployment.yaml"
    $raw = Get-Content $dep -Raw
    $raw = $raw -replace '(?m)^(\s*image:\s*).*$',           "`${1}${ImageBase}:$Tag"
    $raw = $raw -replace '(?m)^(\s*imagePullPolicy:\s*).*$', '${1}IfNotPresent'
    # -NoNewline evita anadir un salto de linea extra al final del YAML.
    Set-Content -Path $dep -Value $raw -NoNewline -Encoding utf8
    Write-Host "  image -> ${ImageBase}:$Tag ; imagePullPolicy -> IfNotPresent" -ForegroundColor Green
}

Write-Host @"

SIGUIENTE PASO:
  kubectl apply -f k8s/component-deployment.yaml
  kubectl apply -f k8s/component-service.yaml
"@ -ForegroundColor Yellow
