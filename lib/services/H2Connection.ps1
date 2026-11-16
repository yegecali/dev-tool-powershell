# H2: URL JDBC (TCP o archivo), herramientas del jar y conexiones guardadas de la consola web.

function Test-H2Server($Cfg) { Test-TcpPort 'localhost' $Cfg.TcpPort }

# Con el servidor arriba se conecta por TCP; si no, abre el archivo directamente (modo embebido).
function Get-H2Url {
    param($Cfg, $Db, [switch]$Tcp)
    if ($Tcp -or (Test-H2Server $Cfg)) { return "jdbc:h2:tcp://localhost:$($Cfg.TcpPort)/$($Db.Name)$($Db.UrlOptions)" }
    $file = (Join-Path $Cfg.BaseDir $Db.Name) -replace '\\', '/'
    "jdbc:h2:file:$file$($Db.UrlOptions)"
}

# Windows PowerShell 5.1 no escapa comillas dobles al pasar argumentos a un exe.
function ConvertTo-NativeArgument([string]$Value) {
    $legacy = $PSVersionTable.PSVersion.Major -lt 7 -or
    ((Get-Variable PSNativeCommandArgumentPassing -ValueOnly -ErrorAction SilentlyContinue) -eq 'Legacy')
    if ($legacy) { $Value -replace '"', '\"' } else { $Value }
}

function Invoke-H2Tool {
    param($Cfg, [string]$Class, [string[]]$Arguments)
    $java = Get-H2JavaExe $Cfg
    $jar = Find-H2Jar $Cfg
    $res = Invoke-Native -FilePath $java -ArgumentList (@('-cp', $jar, $Class) + $Arguments)
    $errors = @($res.Output | Where-Object { $_ -match '^(Error: |Exception in thread|org\.h2\.jdbc\.\w+Exception)' })
    if ($res.ExitCode -ne 0 -or $errors.Count -gt 0) {
        $msg = if ($errors) { $errors -join ' ' } else { $res.Output -join ' ' }
        throw "H2: $($msg -replace '\s*\[\d+-\d+\]$', '')"
    }
    $res.Output
}

# Password vacio: PS 5.1 descarta argumentos '' (hay que pasar '""'); PS 7 si pasa '' correctamente.
# -CommandLine: para Start-Process, que recibe la linea ya armada.
function Get-H2ConnectionArgs($Cfg, $Db, [switch]$CommandLine) {
    $legacy = $PSVersionTable.PSVersion.Major -lt 7 -or
    ((Get-Variable PSNativeCommandArgumentPassing -ValueOnly -ErrorAction SilentlyContinue) -eq 'Legacy')
    $password = if ($Db.Password) { $Db.Password } elseif ($CommandLine -or $legacy) { '""' } else { '' }
    @('-url', (Get-H2Url $Cfg $Db), '-user', $Db.User, '-password', $password)
}

# Archivo de la consola web con una conexion guardada por cada base de h2.json (aparecen en el desplegable).
function Write-H2ConsoleSettings {
    param($Cfg)
    $lines = @('webAllowOthers=' + $Cfg.AllowOthers.ToString().ToLower(), "webPort=$($Cfg.WebPort)", 'webSSL=false')
    $i = 0
    foreach ($db in $Cfg.Databases) {
        $url = Get-H2Url $Cfg $db -Tcp
        $lines += ("{0}=H2 {1}|org.h2.Driver|{2}|{3}" -f $i, $db.Name, ($url -replace ':', '\:' -replace '=', '\='), $db.User)
        $i++
    }
    Set-Content -Path (Join-Path $Cfg.BaseDir '.h2.server.properties') -Value $lines -Encoding ASCII
}
