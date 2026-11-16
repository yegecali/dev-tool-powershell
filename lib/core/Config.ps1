# Lectura de configuracion JSON, rutas, listas de argumentos y conversion del "data" a tipos simples.

function Read-JsonFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path $Path)) { throw "No existe el archivo: $Path" }
    try {
        Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        throw "JSON invalido en '$Path': $($_.Exception.Message)"
    }
}

# Lee una propiedad anidada ('a.b.c') sin romper con StrictMode si no existe.
function Get-ConfigValue {
    param($Object, [Parameter(Mandatory)][string]$Path, $Default = $null)
    $current = $Object
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $current) { return $Default }
        $prop = $current.PSObject.Properties[$part]
        if ($null -eq $prop) { return $Default }
        $current = $prop.Value
    }
    if ($null -eq $current -or ($current -is [string] -and $current.Trim() -eq '')) { return $Default }
    return $current
}

# Expande variables de entorno (%VAR%) y resuelve rutas relativas contra $BaseDir.
function Resolve-ConfigPath {
    param([string]$Path, [string]$BaseDir)
    if (-not $Path) { return $null }
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [IO.Path]::IsPathRooted($expanded)) { $expanded = Join-Path $BaseDir $expanded }
    [IO.Path]::GetFullPath($expanded).TrimEnd('\')
}

# Lineas de un archivo (una por valor, sin vacias): para -MessageFile / -SummaryFile.
function Read-ValueFile([string]$Path, [string]$What) {
    if (-not (Test-Path $Path -PathType Leaf)) { throw (New-UsageError "No existe el archivo de $What : $Path") }
    $values = @(Get-Content $Path -Encoding UTF8 | Where-Object { $_.Trim() -ne '' })
    if ($values.Count -eq 0) { throw (New-UsageError "El archivo de $What esta vacio: $Path") }
    , $values
}

# Listas que llegan como "a,b,c": con "powershell -File" (dev-tool.cmd) PowerShell no arma arrays,
# y un [int[]] recibiria "8080,9092" como 80809092. Por eso estos parametros son texto y se separan aca.
function Split-ListArgument([string[]]$Values) {
    @($Values | ForEach-Object { "$_" -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function ConvertTo-PortList([string[]]$Values) {
    @(Split-ListArgument $Values | ForEach-Object { $_ -split '\s+' } | Where-Object { $_ } | ForEach-Object {
            if ($_ -notmatch '^\d{1,5}$' -or [int]$_ -lt 1 -or [int]$_ -gt 65535) { throw (New-UsageError "Puerto invalido: '$_' (1-65535).") }
            [int]$_
        })
}

# Convierte el "data" a tipos simples antes de ConvertTo-Json:
# - los textos de Get-Content traen propiedades ocultas (PSPath, PSProvider...) que en PS 5.1 se serializan
#   y pueden colgar ConvertTo-Json; aqui quedan como texto plano
# - objetos/diccionarios -> diccionario ordenado; fechas -> ISO 8601; valores vacios ($(if) sin else) -> $null
function ConvertTo-PlainData($Value, [int]$Depth = 0) {
    if ($Depth -gt 15) { return "$Value" }
    if ($null -eq $Value) { return $null }
    if ($Value -is [string]) { return [string]$Value.ToString() }
    if ($Value -is [char] -or $Value -is [guid] -or $Value -is [enum]) { return "$Value" }
    if ($Value -is [bool] -or $Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [single] -or $Value -is [int16] -or $Value -is [byte]) { return $Value }
    if ($Value -is [datetime]) { return $Value.ToString('o') }
    if ($Value -is [DateTimeOffset]) { return $Value.ToString('o') }
    if ($Value -is [TimeSpan]) { return [math]::Round($Value.TotalSeconds, 3) }
    if ($Value -is [System.IO.FileSystemInfo]) { return $Value.FullName }
    if ($Value -is [System.Collections.IDictionary]) {
        $d = [ordered]@{}
        foreach ($k in $Value.Keys) { $d["$k"] = ConvertTo-PlainData $Value[$k] ($Depth + 1) }
        return $d
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        return , @(foreach ($item in $Value) { ConvertTo-PlainData $item ($Depth + 1) })
    }
    if ($Value -is [System.Management.Automation.PSCustomObject]) {
        $d = [ordered]@{}
        foreach ($p in $Value.PSObject.Properties) { $d[$p.Name] = ConvertTo-PlainData $p.Value ($Depth + 1) }
        return $d
    }
    "$Value"
}
