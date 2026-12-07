<#
    Laboratory 8 — Helpers compartidos para hablar con el daemon de Docker.
    Se carga con dot-sourcing desde build-and-push.ps1 y export-image.ps1.
#>

function Test-DockerUp {
    <#
        Devuelve $true si el daemon responde.

        El cuidado con $ErrorActionPreference no es cosmetico. En Windows
        PowerShell 5.1, redirigir el stderr de un EJECUTABLE NATIVO -como
        'docker info 2>$null'- envuelve cada linea en un ErrorRecord de tipo
        NativeCommandError. Con $ErrorActionPreference = 'Stop' activo, ese
        ErrorRecord aborta el script en seco, antes de que se pueda siquiera
        mirar $LASTEXITCODE. El sintoma es desconcertante: el script muere
        justo en la comprobacion que existia para detectar que Docker estaba
        parado y arrancarlo.
    #>
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        docker info 2>&1 | Out-Null
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    } finally {
        $ErrorActionPreference = $old
    }
}

function Find-DockerDesktop {
    <#
        Localiza "Docker Desktop.exe". No se asume Archivos de programa: Docker
        Desktop admite instalarse en otra unidad. Se deduce primero de la ruta
        de la propia CLI, que vive en <raiz>/resources/bin/docker.exe.
    #>
    $cli = (Get-Command docker -ErrorAction SilentlyContinue).Source
    if ($cli) {
        $root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $cli))
        $cand = Join-Path $root "Docker Desktop.exe"
        if (Test-Path $cand) { return $cand }
    }
    foreach ($c in @((Join-Path $env:ProgramFiles        "Docker/Docker/Docker Desktop.exe"),
                     (Join-Path ${env:ProgramFiles(x86)} "Docker/Docker/Docker Desktop.exe"),
                     (Join-Path $env:LOCALAPPDATA        "Docker/Docker Desktop.exe"))) {
        if ($c -and (Test-Path $c)) { return $c }
    }
    return $null
}

function Assert-DockerRunning {
    <#
        Garantiza que el daemon esta listo, arrancando Docker Desktop si hace
        falta. Lanza una excepcion si no se consigue.
    #>
    [CmdletBinding()]
    param([int]$TimeoutSeconds = 240)

    if (Test-DockerUp) {
        Write-Host "  daemon OK" -ForegroundColor Green
        return
    }

    $dd = Find-DockerDesktop
    if (-not $dd) {
        throw "Docker no responde y no se localizo Docker Desktop. Arrancalo a mano y reintenta."
    }

    Write-Host "  Docker parado. Arrancando: $dd" -ForegroundColor Yellow
    Start-Process $dd

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    Write-Host "  Esperando al daemon" -NoNewline
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 3
        if (Test-DockerUp) {
            Write-Host ""
            Write-Host "  daemon OK" -ForegroundColor Green
            return
        }
        Write-Host "." -NoNewline
    }
    Write-Host ""
    throw "Docker Desktop no llego a estar listo en $TimeoutSeconds s."
}
