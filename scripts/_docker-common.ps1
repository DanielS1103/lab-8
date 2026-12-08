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

function Invoke-Docker {
    <#
        Ejecuta un comando de docker y lanza una excepcion solo si el CODIGO DE
        SALIDA es distinto de cero.

        Hace falta porque BuildKit escribe TODO su progreso de build en stderr,
        no en stdout. En Windows PowerShell 5.1, en cuanto el stderr del script
        se redirige -y basta con que quien lo invoca haga 'script.ps1 2>&1' o
        lo canalice a un fichero- cada una de esas lineas se convierte en un
        ErrorRecord de NativeCommandError. Con $ErrorActionPreference = 'Stop',
        la primera linea de progreso aborta el build.

        Para un ejecutable nativo, el unico indicador fiable de fracaso es
        $LASTEXITCODE; el stderr es solo un canal de salida mas.
    #>
    # SIN [CmdletBinding()] y SIN bloque param() a proposito. Una funcion
    # avanzada expone los parametros comunes de PowerShell, y entonces un flag
    # corto de docker se intenta enlazar contra ellos: '-o' de 'docker save -o'
    # choca con -OutVariable y -OutBuffer y falla con "el nombre de parametro
    # 'o' es ambiguo", sin llegar nunca a ejecutar docker. Con la funcion
    # simple, $args recoge todos los argumentos verbatim.
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & docker @args
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $old
    }
    if ($code -ne 0) {
        throw "'docker $($args -join ' ')' fallo con codigo $code"
    }
}

function Get-DockerHubUser {
    <#
        Devuelve el usuario de Docker Hub con sesion iniciada, o $null.

        No basta con mirar 'auths' en ~/.docker/config.json: Docker Desktop usa
        un ALMACEN DE CREDENCIALES externo ("credsStore": "desktop", que guarda
        en el Administrador de credenciales de Windows), y en ese caso 'auths'
        queda VACIO aunque la sesion exista. Comprobarlo solo ahi hace creer que
        no hay sesion y dispara un 'docker login' innecesario.

        Tampoco sirve 'docker info --format {{.Username}}': ese campo ya no
        existe en el struct de info de Docker 29 y el template falla.

        La via fiable es preguntarle al propio helper de credenciales.
    #>
    $cfgPath = Join-Path $env:USERPROFILE ".docker/config.json"
    if (-not (Test-Path $cfgPath)) { return $null }

    try { $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json } catch { return $null }

    # 1) Almacen externo de credenciales.
    if ($cfg.credsStore) {
        $helper = "docker-credential-$($cfg.credsStore)"
        if (Get-Command $helper -ErrorAction SilentlyContinue) {
            $old = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $raw = ("" | & $helper list) 2>$null | Out-String
                if ($raw.Trim()) {
                    $map = $raw | ConvertFrom-Json
                    foreach ($prop in $map.PSObject.Properties) {
                        if ($prop.Name -match 'index\.docker\.io/v1/?$' -and $prop.Value) {
                            return [string]$prop.Value
                        }
                    }
                }
            } catch { } finally { $ErrorActionPreference = $old }
        }
    }

    # 2) Credenciales en claro dentro de config.json (auth = base64 "usuario:token").
    if ($cfg.auths) {
        foreach ($prop in $cfg.auths.PSObject.Properties) {
            if ($prop.Name -match 'docker\.io' -and $prop.Value.auth) {
                try {
                    $dec = [Text.Encoding]::UTF8.GetString(
                        [Convert]::FromBase64String($prop.Value.auth))
                    return $dec.Split(':')[0]
                } catch { }
            }
        }
    }

    return $null
}
