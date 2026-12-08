<#
.SYNOPSIS
    Laboratory 8 - §9.1  Crea la VM de Azure que sera el tercer nodo del cluster.

.DESCRIPTION
    Crea un grupo de recursos y una VM Ubuntu Server 24.04 LTS que se unira al
    cluster como agente de k3s a traves del tailnet.

    POR QUE DESCUBRE EL SKU EN VEZ DE FIJARLO
    El enunciado y casi toda la documentacion asumen 'Standard_B1s'. En las
    suscripciones Azure for Students esa SKU ya no se ofrece en muchas regiones,
    y el error que devuelve 'az vm create' no dice que la SKU no este disponible,
    sino que la operacion no es valida para la suscripcion. Para no perder tiempo
    adivinando region por region, este script consulta primero que SKUs de la
    familia B estan realmente disponibles y elige la primera que sirva.

    REQUISITOS MINIMOS DE k3s PARA UN AGENTE
    1 vCPU / 512 MB. Todas las SKUs candidatas los cumplen holgadamente.

    SEGURIDAD DE RED
    El unico puerto entrante es el 22 (SSH), y solo para el arranque inicial.
    TODO el trafico del cluster -plano de control y red de pods- viaja por el
    tailnet, que se establece con conexiones SALIENTES. Por eso no hace falta
    abrir el 6443 ni el 8472 en el NSG: es una propiedad de diseno de la VPN,
    no un descuido.

.PARAMETER Location
    Region de Azure. Por defecto eastus2, que es de las mas baratas y con mejor
    disponibilidad de SKUs para suscripciones de estudiante.

.PARAMETER AdminUser
    Usuario de la VM. Se usa 'lab8' para que coincida con las VMs locales y los
    scripts sean identicos en los tres nodos.

.EXAMPLE
    .\30-create-azure-vm.ps1
    .\30-create-azure-vm.ps1 -Location brazilsouth
#>
[CmdletBinding()]
param(
    [string]$Location      = "northcentralus",
    [string]$ResourceGroup = "lab8-reliability",
    [string]$VmName        = "cloud-azure",
    [string]$AdminUser     = "lab8",
    [string]$SshPublicKey  = "$HOME\.ssh\lab8_ed25519.pub",
    [string]$Size          = "",
    [string]$Subscription  = "Azure for Students"
)

$ErrorActionPreference = "Stop"

# El instalador de winget no anade az al PATH de la sesion ya abierta.
$AzCmd = "az"
if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
    $candidate = "C:\Program Files\Microsoft SDKs\Azure\CLI2\wbin\az.cmd"
    if (-not (Test-Path $candidate)) { throw "No se encontro el CLI de Azure. Instalalo con: winget install Microsoft.AzureCLI" }
    $AzCmd = $candidate
}

# az escribe avisos por stderr (deprecaciones, "offline list of images", ...)
# incluso cuando el comando termina bien. Eso crea DOS problemas distintos:
#
#   1. Con $ErrorActionPreference='Stop', PowerShell 5.1 convierte cada linea de
#      stderr de un ejecutable nativo en un NativeCommandError y aborta el
#      script aunque el codigo de salida sea 0.
#   2. Si se captura con 2>&1 para poder mostrarla, esas lineas se MEZCLAN con
#      la salida estandar; al hacer ConvertFrom-Json el parseo revienta con
#      "Primitivo JSON no valido: WARNING".
#
# La solucion correcta es mandar stderr a un fichero aparte: la salida queda
# limpia para parsear y el diagnostico sigue disponible si algo falla.
function Invoke-Az {
    $errFile = [System.IO.Path]::GetTempFileName()
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out  = & $AzCmd @args 2>$errFile
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }

    if ($code -ne 0) {
        Get-Content $errFile -ErrorAction SilentlyContinue |
            ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
        Remove-Item $errFile -Force -ErrorAction SilentlyContinue
        throw "'az $($args -join ' ')' fallo con codigo $code"
    }
    Remove-Item $errFile -Force -ErrorAction SilentlyContinue
    return $out
}

Write-Host "`n=== Laboratory 8 - nodo en la nube (Azure) ===" -ForegroundColor Cyan

# --------------------------------------------------------------- 1. Cuenta ---
Write-Host "`n[1/5] Suscripcion" -ForegroundColor Cyan

# Una cuenta institucional suele ver DOS suscripciones: la que administra la
# universidad y la personal de Azure for Students. 'az login' deja por defecto
# la primera que encuentra, que normalmente es la institucional, y ahi el
# estudiante no tiene permiso ni para crear un grupo de recursos. El error que
# devuelve -AuthorizationFailed sobre .../resourcegroups/write- no insinua en
# ningun momento que el problema sea estar en la suscripcion equivocada.
$subs = (Invoke-Az account list --all --output json) -join "`n" | ConvertFrom-Json
$target = $subs | Where-Object { $_.name -eq $Subscription } | Select-Object -First 1
if (-not $target) {
    Write-Host "  AVISO: no se encontro la suscripcion '$Subscription'." -ForegroundColor Yellow
    Write-Host "  Disponibles: $(($subs | ForEach-Object { $_.name }) -join ', ')" -ForegroundColor Yellow
    $target = $subs | Where-Object { $_.isDefault } | Select-Object -First 1
} else {
    Invoke-Az account set --subscription $target.id | Out-Null
}

$acct = (Invoke-Az account show --output json) -join "`n" | ConvertFrom-Json
Write-Host "  suscripcion : $($acct.name)"
Write-Host "  id          : $($acct.id)"
Write-Host "  estado      : $($acct.state)"
if ($acct.state -ne "Enabled") { throw "La suscripcion no esta habilitada." }

if (-not (Test-Path $SshPublicKey)) {
    throw "No se encontro la clave publica $SshPublicKey. Generala con: ssh-keygen -t ed25519 -f `$HOME\.ssh\lab8_ed25519 -N ''"
}

# ------------------------------------------------------------------ 2. SKU ---
Write-Host "`n[2/5] SKU disponible en $Location" -ForegroundColor Cyan
$Arch = ""
if ($Size) {
    Write-Host "  forzada por parametro: $Size"
} else {
    # ORDEN DE PREFERENCIA, y por que:
    #
    # B1s / B1ms son las del enunciado, pero en Azure for Students estan
    # restringidas (NotAvailableForSubscription) en TODAS las regiones que se
    # probaron. Por eso el script descubre en vez de asumir.
    #
    # B2pts_v2 va antes que B2ats_v2 a proposito: es ARM64 (Ampere). La imagen
    # del componente se publico multi-arquitectura precisamente para esto, asi
    # que elegirla no cuesta nada y ademas demuestra algo que el enunciado no
    # llega a plantear: el cluster tambien abstrae la ARQUITECTURA DE CPU. Los
    # nodos locales son x86_64 y el de la nube aarch64, y el Deployment es el
    # mismo para los tres.
    $candidates = @("Standard_B1s", "Standard_B1ms", "Standard_B2pts_v2", "Standard_B2ats_v2", "Standard_B2s")

    $raw = (Invoke-Az vm list-skus --location $Location --resource-type virtualMachines --all --output json) -join "`n"
    $skus = $raw | ConvertFrom-Json

    foreach ($c in $candidates) {
        $sku = $skus | Where-Object { $_.name -eq $c } | Select-Object -First 1
        if (-not $sku) { Write-Host "  $c : no existe en la region" -ForegroundColor DarkGray; continue }
        $blocked = $sku.restrictions | Where-Object { $_.reasonCode }
        if ($blocked) {
            Write-Host "  $c : restringida ($($blocked[0].reasonCode))" -ForegroundColor DarkGray
            continue
        }
        $Size = $c
        $Arch = ($sku.capabilities | Where-Object { $_.name -eq "CpuArchitectureType" }).value
        $cpus = ($sku.capabilities | Where-Object { $_.name -eq "vCPUs" }).value
        $mem  = ($sku.capabilities | Where-Object { $_.name -eq "MemoryGB" }).value
        Write-Host "  $c : DISPONIBLE  ($Arch, $cpus vCPU / $mem GB)" -ForegroundColor Green
        break
    }
    if (-not $Size) {
        throw "Ninguna SKU de la familia B esta disponible en $Location. Prueba otra region: -Location eastus / westus3 / centralus"
    }
}

# --------------------------------------------------------------- 3. Imagen ---
Write-Host "`n[3/5] Imagen de Ubuntu 24.04" -ForegroundColor Cyan
# El alias 'Ubuntu2404' existe en az >= 2.60 pero no en todas las ramas; si no
# esta, se busca la URN completa de Canonical.
# La imagen debe coincidir con la arquitectura de la SKU elegida. El alias
# Ubuntu2404 es x64; para ARM hay que dar la URN con el SKU 'server-arm64'.
if (-not $Arch) { $Arch = "x64" }
if ($Arch -eq "Arm64") {
    $Image = "Canonical:ubuntu-24_04-lts:server-arm64:latest"
    Write-Host "  SKU ARM64 -> $Image"
    Write-Host "  (funciona porque la imagen del componente es multi-arquitectura)" -ForegroundColor DarkGray
    $aliasOk = $true
}

if ($Arch -ne "Arm64") {

$Image = "Ubuntu2404"

# OJO: 'az vm image list' escribe por stderr el aviso "You are viewing an
# offline list of images". Si se captura con 2>&1 y se intenta ConvertFrom-Json,
# el parseo revienta y parece que el alias no existe, cuando si existe. Por eso
# aqui se pide tsv y se filtran las lineas que no sean el dato.
$aliasOk = $false
try {
    $out = Invoke-Az vm image list --output tsv --query "[?urnAlias=='Ubuntu2404'].urnAlias"
    if ($out -and ($out -join '') -match 'Ubuntu2404') { $aliasOk = $true }
} catch { $aliasOk = $false }

if ($aliasOk) {
    Write-Host "  usando el alias Ubuntu2404"
} else {
    # Respaldo: la URN completa. Para 24.04 el nombre largo esta en el OFFER
    # (ubuntu-24_04-lts), no en el SKU, que es simplemente 'server'. Es distinto
    # de 22.04, donde el offer era 0001-com-ubuntu-server-jammy.
    Write-Host "  el alias no esta disponible; buscando la URN de Canonical..."
    $skuOut = (Invoke-Az vm image list-skus --publisher Canonical --offer ubuntu-24_04-lts --location $Location --output tsv --query "[].name")
    $skus = @($skuOut | Where-Object { $_ -and $_ -notmatch 'WARNING' } | ForEach-Object { $_.Trim() })
    $pick = $skus | Where-Object { $_ -eq "server" } | Select-Object -First 1
    if (-not $pick) { $pick = $skus | Where-Object { $_ -notmatch "arm|pro|minimal" } | Select-Object -First 1 }
    if (-not $pick) { throw "No se encontro ninguna SKU de Ubuntu 24.04 de Canonical en $Location." }
    $Image = "Canonical:ubuntu-24_04-lts:${pick}:latest"
    Write-Host "  URN: $Image"
}

}

# ------------------------------------------------------- 4. Grupo + maquina --
Write-Host "`n[4/5] Creando recursos" -ForegroundColor Cyan
Invoke-Az group create --name $ResourceGroup --location $Location --output none | Out-Null
Write-Host "  grupo de recursos '$ResourceGroup' listo"

Write-Host "  creando la VM (tarda 1-3 min)..."
$vmJson = (Invoke-Az vm create `
    --resource-group $ResourceGroup `
    --name $VmName `
    --image $Image `
    --size $Size `
    --admin-username $AdminUser `
    --ssh-key-values $SshPublicKey `
    --public-ip-sku Standard `
    --os-disk-size-gb 30 `
    --nsg-rule SSH `
    --output json) -join "`n" | ConvertFrom-Json

$PublicIp = $vmJson.publicIpAddress
Write-Host "  VM creada. IP publica: $PublicIp" -ForegroundColor Green

# -------------------------------------------------------- 5. Verificar SSH ---
Write-Host "`n[5/5] Comprobando el acceso por SSH" -ForegroundColor Cyan
$ok = $false
foreach ($i in 1..30) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $r = & ssh -i ($SshPublicKey -replace '\.pub$','') `
               -o StrictHostKeyChecking=accept-new -o ConnectTimeout=8 -o BatchMode=yes `
               "$AdminUser@$PublicIp" "hostname -s; uname -m" 2>&1
    $code = $LASTEXITCODE
    $ErrorActionPreference = $old
    if ($code -eq 0) { Write-Host "  conectado: $($r -join ' / ')" -ForegroundColor Green; $ok = $true; break }
    Start-Sleep -Seconds 5
}
if (-not $ok) { throw "La VM se creo pero no responde por SSH en $PublicIp" }

Write-Host @"

=== Listo ===
  nombre de nodo : $VmName
  IP publica     : $PublicIp
  usuario        : $AdminUser
  SKU            : $Size   en $Location

SIGUIENTE PASO - unir los tres nodos al tailnet:

    bash scripts/31-join-tailnet-inplace.sh      (ver cabecera del script)

CUANDO TERMINES EL LABORATORIO, borra todo para no gastar credito:

    az group delete --name $ResourceGroup --yes --no-wait
"@ -ForegroundColor Yellow
