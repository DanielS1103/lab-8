<#
.SYNOPSIS
    Laboratory 8 — Crea las VMs Ubuntu que haran de nodos locales del cluster k3s.

.DESCRIPTION
    Fase 1 del laboratorio: dos "maquinas fisicas" en una LAN. Se modelan como
    dos VMs de VirtualBox con DOS interfaces de red cada una:

        NIC1 = NAT       -> salida a internet (apt, get.k3s.io, Docker Hub)
        NIC2 = Host-Only -> la LAN entre nodos, 192.168.56.0/24

    Se usa Host-Only en vez de Bridged a proposito: el bridging sobre adaptadores
    Wi-Fi falla con bastantes drivers inalambricos, mientras que la red host-only
    es estable y ademas es alcanzable desde Windows (lo que permite usar el
    kubectl instalado en el host).

    Las VMs se crean en D: porque C: tiene poco espacio libre.

.PARAMETER Clone
    En vez de crear machine-a, clona machine-a (ya instalada) en machine-b.
    Ejecutar SOLO despues de haber instalado Ubuntu en machine-a y haberla apagado.

.EXAMPLE
    .\00-create-vms.ps1 -IsoPath "D:\iso\ubuntu-24.04-live-server-amd64.iso"
    # ...instalar Ubuntu por GUI, apagar la VM...
    .\00-create-vms.ps1 -Clone
#>
[CmdletBinding()]
param(
    [string]$IsoPath,
    [string]$VMBase  = "D:\VMs",
    [string]$NameA   = "machine-a",
    [string]$NameB   = "machine-b",
    [switch]$Clone
)

$ErrorActionPreference = "Stop"

$VBoxManage = "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe"
if (-not (Test-Path $VBoxManage)) {
    throw "No se encontro VBoxManage en $VBoxManage"
}

function Invoke-VBox {
    param([Parameter(ValueFromRemainingArguments = $true)]$Args)
    Write-Host "  VBoxManage $($Args -join ' ')" -ForegroundColor DarkGray
    & $VBoxManage @Args
    if ($LASTEXITCODE -ne 0) { throw "VBoxManage fallo con codigo $LASTEXITCODE" }
}

# ---------------------------------------------------------------- clonado ----
if ($Clone) {
    Write-Host "`n=== Clonando $NameA -> $NameB ===" -ForegroundColor Cyan

    $state = (& $VBoxManage showvminfo $NameA --machinereadable | Select-String '^VMState=').ToString()
    if ($state -notmatch 'poweroff') {
        throw "$NameA debe estar APAGADA para clonarla. Estado actual: $state"
    }

    # --mac-address-policy KeepNATMACs regenera las MAC de los adaptadores no-NAT,
    # necesario para que las dos VMs no colisionen en la red host-only.
    Invoke-VBox clonevm $NameA --name $NameB --basefolder $VMBase `
        --mode machine --mac-address-policy AllGenerateNew --register

    Invoke-VBox modifyvm $NameB --cpus 1 --memory 1536

    Write-Host "`nOK. $NameB creada." -ForegroundColor Green
    Write-Host @"

SIGUIENTE PASO (critico):
  Arranca $NameB y ejecuta DENTRO de ella scripts/12-prepare-clone.sh.
  Un clon hereda /etc/machine-id del original; dos nodos con el mismo
  machine-id hacen que kubelet pelee por el registro del nodo y el cluster
  se comporte de forma erratica.
"@ -ForegroundColor Yellow
    return
}

# ------------------------------------------------------- creacion machine-a ---
if (-not $IsoPath) { throw "Falta -IsoPath (ISO de Ubuntu Server 24.04 LTS)" }
if (-not (Test-Path $IsoPath)) { throw "No existe el ISO: $IsoPath" }

Write-Host "`n=== Red host-only ===" -ForegroundColor Cyan

# El nombre del adaptador host-only puede estar localizado segun el idioma de
# Windows, asi que se detecta por su IP (192.168.56.1) en vez de hardcodearlo.
$hostonlyRaw = & $VBoxManage list hostonlyifs
$hostOnlyName = $null
$currentName  = $null
foreach ($line in $hostonlyRaw) {
    if ($line -match '^Name:\s+(.+?)\s*$')      { $currentName = $Matches[1] }
    if ($line -match '^IPAddress:\s+192\.168\.56\.1\s*$') { $hostOnlyName = $currentName; break }
}

if (-not $hostOnlyName) {
    Write-Host "No hay adaptador host-only en 192.168.56.1; creando uno..." -ForegroundColor Yellow
    $created = & $VBoxManage hostonlyif create
    if ($created -match "'(.+)'") { $hostOnlyName = $Matches[1] }
    Invoke-VBox hostonlyif ipconfig $hostOnlyName --ip 192.168.56.1 --netmask 255.255.255.0
}
Write-Host "Adaptador host-only: $hostOnlyName" -ForegroundColor Green

Write-Host "`n=== Creando $NameA ===" -ForegroundColor Cyan

New-Item -ItemType Directory -Force -Path $VMBase | Out-Null

Invoke-VBox createvm --name $NameA --ostype Ubuntu24_LTS_64 --basefolder $VMBase --register

# k3s server: minimo oficial 2 cores / 2 GB. Se dan 2.5 GB de margen.
Invoke-VBox modifyvm $NameA --cpus 2 --memory 2560 --vram 16 `
    --graphicscontroller vmsvga --ioapic on --rtcuseutc on

Invoke-VBox modifyvm $NameA --nic1 nat      --nictype1 virtio
Invoke-VBox modifyvm $NameA --nic2 hostonly --nictype2 virtio --hostonlyadapter2 $hostOnlyName

$vdi = Join-Path $VMBase "$NameA\$NameA.vdi"
Invoke-VBox createmedium disk --filename $vdi --size 20480 --format VDI
Invoke-VBox storagectl $NameA --name "SATA" --add sata --controller IntelAhci --portcount 2
Invoke-VBox storageattach $NameA --storagectl "SATA" --port 0 --device 0 --type hdd      --medium $vdi
Invoke-VBox storageattach $NameA --storagectl "SATA" --port 1 --device 0 --type dvddrive --medium $IsoPath
Invoke-VBox modifyvm $NameA --boot1 dvd --boot2 disk

Write-Host "`nArrancando $NameA..." -ForegroundColor Cyan
Invoke-VBox startvm $NameA --type gui

Write-Host @"

=== INSTALACION DE UBUNTU (manual, ~15 min) ===

En el instalador de Ubuntu Server:
  1. Idioma / teclado: a tu gusto.
  2. Tipo de instalacion: "Ubuntu Server (minimized)" sirve y es mas rapido.
  3. RED — importante:
       enp0s3 (NAT)       -> DHCP (asi sale a internet)
       enp0s8 (host-only) -> Edit IPv4 > Manual
                             Subnet  192.168.56.0/24
                             Address 192.168.56.10
                             Gateway (vacio)
                             Name servers (vacio)
  4. Perfil: hostname = machine-a
  5. "Install OpenSSH server" -> MARCAR (hace falta para administrarla desde Windows).
  6. Snaps: ninguno.
  7. Al terminar, "Reboot Now" y luego APAGA la VM (sudo poweroff).

Despues:
  .\00-create-vms.ps1 -Clone      # crea machine-b
"@ -ForegroundColor Yellow
