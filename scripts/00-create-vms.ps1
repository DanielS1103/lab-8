<#
.SYNOPSIS
    Laboratory 8 — Crea las VMs Ubuntu que haran de nodos locales del cluster k3s.

.DESCRIPTION
    Fase 1 del laboratorio: dos "maquinas fisicas" en una LAN. Se modelan como
    dos VMs de VirtualBox con DOS interfaces de red cada una:

        NIC1 = NAT       -> salida a internet (apt, get.k3s.io, Docker Hub)
                            + reenvio de puerto para SSH desde Windows
        NIC2 = Host-Only -> la LAN entre nodos, 192.168.56.0/24

    Se usa Host-Only en vez de Bridged a proposito: el bridging sobre
    adaptadores Wi-Fi falla con bastantes drivers inalambricos, mientras que la
    red host-only es estable y ademas alcanzable desde Windows, lo que permite
    usar el kubectl ya instalado en el host.

    El reenvio de puerto sobre la NAT (2222 -> 22 en machine-a, 2223 en
    machine-b) existe como VIA DE ACCESO INDEPENDIENTE: si la IP estatica de la
    red host-only no queda bien configurada, por SSH sobre NAT se entra igual y
    se arregla. Sin el, un error de red dejaria la VM accesible solo por la
    consola grafica.

    Las VMs se crean en D: porque C: tiene poco espacio libre.

.PARAMETER Unattended
    Instala Ubuntu sin intervencion. VirtualBox 7.x soporta el autoinstall de
    Ubuntu Server; se comprueba antes con 'unattended detect'.

.PARAMETER Clone
    En vez de crear machine-a, clona machine-a (ya instalada) en machine-b.
    Ejecutar SOLO despues de instalar Ubuntu en machine-a y apagarla.

.EXAMPLE
    .\00-create-vms.ps1 -Unattended -IsoPath "D:\iso\ubuntu-24.04.5-live-server-amd64.iso"
    .\00-create-vms.ps1 -Clone
#>
[CmdletBinding()]
param(
    [string]$IsoPath,
    [string]$VMBase     = "D:\VMs",
    [string]$NameA      = "machine-a",
    [string]$NameB      = "machine-b",
    # Credenciales de laboratorio. La VM solo es alcanzable desde este equipo
    # (red host-only y un reenvio de puerto atado a 127.0.0.1), nunca desde la
    # LAN ni desde internet. Aun asi, cambialas si vas a dejarla montada.
    [string]$VmUser     = "lab8",
    [string]$VmPassword = "lab8",
    [int]$SshPortA      = 2222,
    [int]$SshPortB      = 2223,
    [switch]$Unattended,
    [switch]$Clone
)

$ErrorActionPreference = "Stop"

$VBoxManage = "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe"
if (-not (Test-Path $VBoxManage)) { throw "No se encontro VBoxManage en $VBoxManage" }

function Invoke-VBox {
    # Igual que con docker: para un ejecutable nativo el unico indicador fiable
    # de fallo es $LASTEXITCODE. VBoxManage escribe avisos por stderr, y con
    # ErrorActionPreference = Stop eso abortaria el script sin motivo.
    param([Parameter(ValueFromRemainingArguments = $true)]$VBoxArgs)
    Write-Host "  VBoxManage $($VBoxArgs -join ' ')" -ForegroundColor DarkGray
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $VBoxManage @VBoxArgs; $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $old }
    if ($code -ne 0) { throw "VBoxManage fallo con codigo $code" }
}

function Test-VmExists {
    param([string]$Name)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $VBoxManage showvminfo $Name --machinereadable 2>&1 | Out-Null; $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $old }
    return ($code -eq 0)
}

function Get-VmState {
    param([string]$Name)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $info = & $VBoxManage showvminfo $Name --machinereadable 2>&1 | Out-String }
    finally { $ErrorActionPreference = $old }
    if ($info -match 'VMState="([^"]+)"') { return $Matches[1] }
    return "unknown"
}

# ---------------------------------------------------------------- clonado ----
if ($Clone) {
    Write-Host "`n=== Clonando $NameA -> $NameB ===" -ForegroundColor Cyan

    $state = Get-VmState $NameA
    if ($state -ne 'poweroff') {
        throw "$NameA debe estar APAGADA para clonarla. Estado actual: $state"
    }
    if (Test-VmExists $NameB) { throw "$NameB ya existe. Borrala antes de volver a clonar." }

    # Las MAC deben regenerarse: si se heredaran, las dos VMs colisionarian en
    # la red host-only. 'clonevm' ya lo hace por defecto; conservarlas exigiria
    # --options=keepallmacs. (VirtualBox 7.2 ya NO acepta --mac-address-policy,
    # que si existe en 'VBoxManage import' y en versiones anteriores de clonevm.)
    Invoke-VBox clonevm $NameA --name $NameB --basefolder $VMBase `
        --mode machine --register

    Invoke-VBox modifyvm $NameB --cpus 1 --memory 1536

    # El reenvio de puerto se hereda del original: hay que cambiarlo o ambas
    # VMs intentarian usar el mismo puerto del host.
    Invoke-VBox modifyvm $NameB --natpf1 delete ssh
    Invoke-VBox modifyvm $NameB --natpf1 "ssh,tcp,127.0.0.1,$SshPortB,,22"

    Write-Host "`nOK. $NameB creada (SSH en 127.0.0.1:$SshPortB)." -ForegroundColor Green
    Write-Host @"

SIGUIENTE PASO (critico):
  Arranca $NameB y ejecuta DENTRO de ella scripts/12-prepare-clone.sh.
  Un clon hereda /etc/machine-id del original; dos nodos con el mismo
  machine-id hacen que los kubelet peleen por el registro del nodo.

  Recien clonada, $NameB tiene la MISMA IP host-only que $NameA, asi que
  entra por el reenvio NAT, que si es distinto:

      ssh -p $SshPortB $VmUser@127.0.0.1
"@ -ForegroundColor Yellow
    return
}

# ------------------------------------------------------- creacion machine-a ---
if (-not $IsoPath) { throw "Falta -IsoPath (ISO de Ubuntu Server 24.04 LTS)" }
if (-not (Test-Path $IsoPath)) { throw "No existe el ISO: $IsoPath" }
if (Test-VmExists $NameA) { throw "$NameA ya existe. Borrala antes de volver a crearla." }

Write-Host "`n=== Red host-only ===" -ForegroundColor Cyan

# El nombre del adaptador host-only puede estar localizado segun el idioma de
# Windows, asi que se detecta por su IP (192.168.56.1), no por su nombre.
$old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$hostonlyRaw = & $VBoxManage list hostonlyifs
$ErrorActionPreference = $old

$hostOnlyName = $null; $currentName = $null
foreach ($line in $hostonlyRaw) {
    if ($line -match '^Name:\s+(.+?)\s*$')               { $currentName = $Matches[1] }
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
# Atado a 127.0.0.1: el puerto NO queda expuesto a la red local.
Invoke-VBox modifyvm $NameA --natpf1 "ssh,tcp,127.0.0.1,$SshPortA,,22"

$vdi = Join-Path $VMBase "$NameA\$NameA.vdi"
Invoke-VBox createmedium disk --filename $vdi --size 20480 --format VDI
Invoke-VBox storagectl $NameA --name "SATA" --add sata --controller IntelAhci --portcount 2
Invoke-VBox storageattach $NameA --storagectl "SATA" --port 0 --device 0 --type hdd      --medium $vdi
Invoke-VBox storageattach $NameA --storagectl "SATA" --port 1 --device 0 --type dvddrive --medium $IsoPath
Invoke-VBox modifyvm $NameA --boot1 dvd --boot2 disk

# ------------------------------------------------------------- desatendida ---
if ($Unattended) {
    Write-Host "`n=== Instalacion desatendida ===" -ForegroundColor Cyan

    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $detect = & $VBoxManage unattended detect --iso=$IsoPath 2>&1 | Out-String
    $ErrorActionPreference = $old
    if ($detect -notmatch 'Unattended installation supported\s*=\s*yes') {
        throw "VirtualBox dice que este ISO NO soporta instalacion desatendida. Usa el modo GUI (sin -Unattended)."
    }
    Write-Host "  el ISO soporta autoinstall" -ForegroundColor Green

    # --hostname exige un FQDN (al menos dos componentes separados por punto).
    # El hostname corto se ajusta despues; k3s solo necesita que sea unico.
    #
    # --post-install-command: la plantilla de autoinstall de VirtualBox NO instala
    # openssh-server (el instalador grafico si lo ofrece como casilla). Sin este
    # flag la VM arranca sin sshd y solo se puede operar por la consola. Verificado
    # en machine-a: 'dpkg -l | grep -c openssh-server' devolvia 0.
    Invoke-VBox unattended install $NameA `
        --iso=$IsoPath `
        --user=$VmUser `
        --password=$VmPassword `
        --full-user-name="Laboratory 8" `
        --hostname="$NameA.lab8.local" `
        --locale=en_US `
        --country=US `
        --time-zone=UTC `
        --post-install-command="apt-get install -y openssh-server" `
        --start-vm=headless

    Write-Host @"

Instalando Ubuntu sin intervencion (headless). Suele tardar 10-20 min.
La VM se apagara o reiniciara sola al terminar.

Para seguir el progreso:
    VBoxManage showvminfo $NameA --machinereadable | Select-String VMState

Cuando este lista, entra por el reenvio NAT:
    ssh -p $SshPortA $VmUser@127.0.0.1
"@ -ForegroundColor Yellow
    return
}

# -------------------------------------------------------------------- GUI ----
Write-Host "`nArrancando $NameA..." -ForegroundColor Cyan
Invoke-VBox startvm $NameA --type gui

Write-Host @"

=== INSTALACION DE UBUNTU (manual, ~15 min) ===

  1. Idioma / teclado: a tu gusto.
  2. Tipo de instalacion: "Ubuntu Server (minimized)" sirve y es mas rapido.
  3. RED — importante:
       enp0s3 (NAT)       -> DHCP
       enp0s8 (host-only) -> Edit IPv4 > Manual
                             Subnet  192.168.56.0/24
                             Address 192.168.56.10
                             Gateway y Name servers: vacios
  4. Perfil: hostname = $NameA, usuario = $VmUser
  5. "Install OpenSSH server" -> MARCAR.
  6. Snaps: ninguno.
  7. Al terminar: "Reboot Now", luego 'sudo poweroff'.

Despues:
  .\00-create-vms.ps1 -Clone
"@ -ForegroundColor Yellow
