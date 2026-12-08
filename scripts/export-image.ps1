<#
.SYNOPSIS
    Laboratory 8 — Alternativa SIN Docker Hub: exporta la imagen a un fichero.

.DESCRIPTION
    El enunciado (§4.3) publica la imagen en Docker Hub, pero eso exige una
    cuenta. Esta via evita el registro por completo: construye la imagen en
    local, la exporta a un .tar y se importa a mano en cada nodo con
    'k3s ctr images import' (ver import-image.sh).

    Compensacion frente a la via con registro:
      + no hace falta cuenta, ni red hacia Docker Hub desde los nodos,
        ni preocuparse por los limites de descarga
      - hay que copiar ~230 MB a cada nodo, y repetirlo en cada cambio
        del componente

    Como todos los nodos de este laboratorio son x86_64 (las VMs de VirtualBox
    y la Standard_B1s de Azure), basta con una imagen amd64; no hace falta el
    build multi-arquitectura de build-and-push.ps1.

    Ajusta ademas el manifiesto: nombre de imagen sin registro e
    imagePullPolicy = Never, para que un fallo de importacion en algun nodo se
    vea como ErrImageNeverPull -claro e inmediato- en vez de como un error
    confuso de descarga contra Docker Hub.

.EXAMPLE
    .\export-image.ps1
#>
[CmdletBinding()]
param(
    [string]$ImageName = "reliability-component",
    [string]$Tag       = "v1",
    [string]$OutDir
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "_docker-common.ps1")

$RepoRoot   = Split-Path -Parent $PSScriptRoot
$ContextDir = Join-Path $RepoRoot "reliability-component"
if (-not $OutDir) { $OutDir = Join-Path $RepoRoot "dist" }
$Ref     = "${ImageName}:${Tag}"
$OutFile = Join-Path $OutDir "$ImageName-$Tag.tar"

Write-Host "`n=== Laboratory 8 — exportar imagen sin registro ===" -ForegroundColor Cyan
Write-Host "  imagen : $Ref"
Write-Host "  destino: $OutFile"

# --------------------------------------------------------- daemon de Docker --
Write-Host "`n[1/4] Comprobando el daemon de Docker" -ForegroundColor Cyan
Assert-DockerRunning

# ------------------------------------------------------------------- build ---
# --load            la imagen queda en el daemon local y no solo en la cache de
#                   build; sin el, 'docker save' no la encontraria.
# --platform        una sola plataforma. Todos los nodos del laboratorio son
#                   x86_64 (VMs de VirtualBox y Standard_B1s de Azure).
# --provenance=false
# --sbom=false      CRITICO para esta via. Por defecto BuildKit adjunta
#                   atestaciones de procedencia y SBOM, y para ello envuelve la
#                   imagen en un INDICE OCI multi-plataforma que ademas incluye
#                   una entrada falsa con plataforma 'unknown/unknown'. Ese
#                   indice lo maneja bien un registro, pero 'k3s ctr images
#                   import' no resuelve de el un manifiesto utilizable, y los
#                   pods acaban fallando al arrancar pese a que la importacion
#                   parecia haber ido bien. Desactivandolas se obtiene una
#                   imagen plana de una sola plataforma, que es lo que containerd
#                   espera de un tar importado a mano.
Write-Host "`n[2/4] Construyendo $Ref" -ForegroundColor Cyan
Invoke-Docker build --load --platform linux/amd64 --provenance=false --sbom=false -t $Ref $ContextDir

# -------------------------------------------------------------------- save ---
Write-Host "`n[3/4] Exportando a .tar" -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Invoke-Docker save -o $OutFile $Ref
$mb = [math]::Round((Get-Item $OutFile).Length / 1MB, 1)
Write-Host "  $OutFile  ($mb MB)" -ForegroundColor Green

# ------------------------------------------------- ajuste del manifiesto -----
Write-Host "`n[4/4] Ajustando k8s/component-deployment.yaml" -ForegroundColor Cyan
$dep = Join-Path $RepoRoot "k8s/component-deployment.yaml"
$raw = Get-Content $dep -Raw
$raw = $raw -replace '(?m)^(\s*image:\s*).*$',            "`${1}$Ref"
$raw = $raw -replace '(?m)^(\s*imagePullPolicy:\s*).*$',  '${1}Never'
Set-Content -Path $dep -Value $raw -NoNewline -Encoding utf8
Write-Host "  image -> $Ref ; imagePullPolicy -> Never" -ForegroundColor Green

Write-Host @"

SIGUIENTE PASO — importar en CADA uno de los tres nodos:

    .\copy-scripts.ps1 -SshUser <usuario> -TargetIp <ip-del-nodo>
    scp "$OutFile" <usuario>@<ip-del-nodo>:~/lab8/

  y dentro de cada nodo:

    bash ~/lab8/import-image.sh ~/lab8/$ImageName-$Tag.tar

  Despues, desde Windows:

    kubectl apply -f k8s/
"@ -ForegroundColor Yellow
