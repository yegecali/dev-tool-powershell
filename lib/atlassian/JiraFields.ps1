# Jira: campos (busqueda y conversion de valores), actualizacion y comentarios sobre ticket/subtareas.

function Get-JiraFieldList {
    param($Cfg)
    if (-not $script:JiraFields) {
        $script:JiraFields = @(Invoke-JiraApi $Cfg -Path '/rest/api/3/field')
    }
    $script:JiraFields
}

function Show-JiraFields {
    param($Cfg, [string]$Filter)
    $fields = Get-JiraFieldList $Cfg
    if ($Filter) { $fields = @($fields | Where-Object { $_.name -like "*$Filter*" -or $_.id -like "*$Filter*" }) }
    $rows = @($fields | Sort-Object name | ForEach-Object {
            [pscustomobject]@{ Id = $_.id; Nombre = $_.name; Tipo = Get-ConfigValue $_ 'schema.type' ''; Items = Get-ConfigValue $_ 'schema.items' '' }
        })
    $rows | Format-Table -AutoSize | Out-Host
    , @($rows | ForEach-Object { [ordered]@{ id = $_.Id; name = $_.Nombre; type = $_.Tipo; items = $_.Items } })
}

# Acepta el id (customfield_10016, labels) o el nombre visible (Story Points, Etiquetas).
function Resolve-JiraField {
    param($Cfg, [string]$Field)
    $fields = Get-JiraFieldList $Cfg
    $byId = @($fields | Where-Object { $_.id -eq $Field })
    if ($byId.Count -gt 0) { return $byId[0] }
    $byName = @($fields | Where-Object { $_.name -eq $Field })
    if ($byName.Count -eq 1) { return $byName[0] }
    if ($byName.Count -gt 1) { throw "Hay varios campos llamados '$Field': $(($byName | ForEach-Object { $_.id }) -join ', '). Usa el id." }
    throw "No existe el campo '$Field'. Usa la accion Fields para buscarlo."
}

# Convierte el texto ingresado al formato que espera Jira segun el schema del campo.
function ConvertTo-JiraFieldValue {
    param($Cfg, $FieldMeta, [string]$Value)
    $type = Get-ConfigValue $FieldMeta 'schema.type' ''
    $items = Get-ConfigValue $FieldMeta 'schema.items' ''
    $system = Get-ConfigValue $FieldMeta 'schema.system' ''
    $custom = Get-ConfigValue $FieldMeta 'schema.custom' ''
    $list = @($Value.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })

    switch ($type) {
        'string' {
            if ($system -in @('description', 'environment') -or $custom -match 'textarea') { return ConvertTo-JiraAdf $Value }
            return $Value
        }
        'number' { return [double]::Parse($Value, [Globalization.CultureInfo]::InvariantCulture) }
        'option' { return @{ value = $Value } }
        'user' { return @{ accountId = (Resolve-JiraAccountId $Cfg $Value) } }
        { $_ -in @('priority', 'resolution', 'version', 'component', 'securitylevel') } { return @{ name = $Value } }
        'array' {
            $converted = switch ($items) {
                'string' { $list }
                'option' { $list | ForEach-Object { @{ value = $_ } } }
                'user' { $list | ForEach-Object { @{ accountId = (Resolve-JiraAccountId $Cfg $_) } } }
                default { $list | ForEach-Object { @{ name = $_ } } }
            }
            return , @($converted)
        }
        default { return $Value }
    }
}

# Issue = solo los tickets indicados; Subtasks = sus subtareas; All = tickets + subtareas.
function Resolve-JiraTargets {
    param($Cfg, [string[]]$Issue, [string]$Target = 'Issue')
    if (-not $Issue) { throw 'Falta el ticket (-Issue).' }
    if ($Target -notin @('Issue', 'Subtasks', 'All')) { throw "-Target debe ser Issue, Subtasks o All." }
    $keys = foreach ($key in $Issue) {
        $k = $key.Trim().ToUpperInvariant()
        if ($Target -in @('Issue', 'All')) { $k }
        if ($Target -in @('Subtasks', 'All')) { Get-JiraSubtaskKeys $Cfg $k }
    }
    $keys = @($keys | Select-Object -Unique)
    if ($keys.Count -eq 0) { throw 'No hay tickets sobre los que operar (el ticket no tiene subtareas?).' }
    $keys
}

function Set-JiraField {
    param($Cfg, [string[]]$Issue, [string]$Field, [string]$Value, [string]$ValueJson, [string]$Target = 'Issue')
    if (-not $Field) { throw 'Falta el campo (-Field).' }
    if (-not $Value -and -not $ValueJson) { throw "Falta el valor (-Value). Para vaciar el campo usa -ValueJson 'null'." }
    $meta = Resolve-JiraField $Cfg $Field
    if ($meta.id -eq 'status') { throw 'El estado no se edita como campo: se cambia con una transicion del workflow.' }

    # Asignaciones explicitas para que un array de un elemento no se desenrolle a escalar
    if ($ValueJson) {
        $converted = ConvertFrom-Json -InputObject $ValueJson
        if ($ValueJson.TrimStart().StartsWith('[')) { $converted = @($converted) }
    }
    else {
        $converted = ConvertTo-JiraFieldValue $Cfg $meta $Value
    }
    $keys = Resolve-JiraTargets $Cfg $Issue $Target
    Write-Log "Actualizando '$($meta.name)' ($($meta.id)) en $($keys -join ', ')" -Level Step
    $updated = foreach ($key in $keys) {
        [void](Invoke-JiraApi $Cfg -Method PUT -Path "/rest/api/3/issue/$key" -Body @{ fields = @{ $meta.id = $converted } })
        $url = "$($Cfg.BaseUrl)/browse/$key"
        Write-Log "$key actualizado.  ->  $url" -Level Ok
        [ordered]@{ key = $key; url = $url }
    }
    [ordered]@{ field = $meta.id; fieldName = $meta.name; issues = @($updated) }
}

function Add-JiraComment {
    param($Cfg, [string[]]$Issue, [string]$Comment, [string]$Target = 'Issue')
    if (-not $Comment) { throw 'Falta el comentario (-Comment).' }
    $keys = Resolve-JiraTargets $Cfg $Issue $Target
    Write-Log "Comentando en $($keys -join ', ')" -Level Step
    $body = @{ body = (ConvertTo-JiraAdf $Comment) }
    $done = foreach ($key in $keys) {
        $res = Invoke-JiraApi $Cfg -Method POST -Path "/rest/api/3/issue/$key/comment" -Body $body
        if ($res) {
            $url = "$($Cfg.BaseUrl)/browse/${key}?focusedCommentId=$($res.id)"
            Write-Log "Comentario agregado en $key  ->  $url" -Level Ok
            [ordered]@{ issue = $key; commentId = $res.id; url = $url }
        }
    }
    , @($done)
}
