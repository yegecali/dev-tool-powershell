# Jira: sesion, tickets y subtareas.

# Texto plano -> Atlassian Document Format (la API v3 exige ADF en description y comentarios).
# Lineas en blanco separan parrafos; saltos de linea simples se mantienen. Acepta "\n" literal.
function ConvertTo-JiraAdf {
    param([string]$Text)
    $normalized = ($Text -replace '\\n', "`n") -replace "`r`n", "`n"
    $paragraphs = New-Object System.Collections.Generic.List[object]
    foreach ($block in ($normalized -split "`n[ \t]*`n")) {
        $nodes = New-Object System.Collections.Generic.List[object]
        $lines = @($block -split "`n")
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i]) { $nodes.Add(@{ type = 'text'; text = $lines[$i] }) }
            if ($i -lt $lines.Count - 1 -and $nodes.Count -gt 0) { $nodes.Add(@{ type = 'hardBreak' }) }
        }
        if ($nodes.Count -gt 0) { $paragraphs.Add(@{ type = 'paragraph'; content = $nodes.ToArray() }) }
    }
    @{ type = 'doc'; version = 1; content = $paragraphs.ToArray() }
}

function Get-JiraMyself {
    param($Cfg)
    if (-not $script:JiraMyself) {
        $script:JiraMyself = Invoke-JiraApi $Cfg -Path '/rest/api/3/myself'
    }
    $script:JiraMyself
}

function Show-JiraMyself {
    param($Cfg)
    Write-Log "Verificando sesion en $($Cfg.BaseUrl)" -Level Step
    $me = Get-JiraMyself $Cfg
    $mail = Get-ConfigValue $me 'emailAddress' '(oculto)'
    Write-Log "Conectado como $($me.displayName) <$mail> (accountId $($me.accountId))" -Level Ok
    if ($Cfg.Email -and $mail -ne '(oculto)' -and $mail -ne $Cfg.Email) {
        Write-Log "La cookie pertenece a $mail, no a $($Cfg.Email)." -Level Warn
    }
    if ($Cfg.CookieExpiresAt) {
        $left = $Cfg.CookieExpiresAt - [DateTimeOffset]::UtcNow
        Write-Log "La cookie vence el $($Cfg.CookieExpiresAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm')) ($(Format-RelativeTime $left))." -Level $(if ($left.TotalHours -lt 24) { 'Warn' } else { 'Info' })
    }
    [ordered]@{
        displayName = $me.displayName; email = $mail; accountId = $me.accountId; site = $Cfg.BaseUrl
        cookieExpiresAt = $(if ($Cfg.CookieExpiresAt) { $Cfg.CookieExpiresAt.ToString('o') } else { $null })
    }
}

function Get-JiraIssue {
    param($Cfg, [string]$Key, [string]$Fields = 'summary,status,issuetype,project,subtasks,parent')
    Invoke-JiraApi $Cfg -Path "/rest/api/3/issue/$($Key.Trim().ToUpperInvariant())" -Query @{ fields = $Fields }
}

function Get-JiraSubtaskKeys {
    param($Cfg, [string]$Key)
    @((Get-JiraIssue $Cfg $Key 'subtasks').fields.subtasks | ForEach-Object { $_.key })
}

function Show-JiraSubtasks {
    param($Cfg, [string[]]$Issue)
    if (-not $Issue) { throw 'Falta el ticket (-Issue).' }
    $result = foreach ($key in $Issue) {
        $i = Get-JiraIssue $Cfg $key
        Write-Log "$($i.key) [$($i.fields.issuetype.name) | $($i.fields.status.name)] $($i.fields.summary)" -Level Step
        Write-Log "$($Cfg.BaseUrl)/browse/$($i.key)"
        $subs = @($i.fields.subtasks | ForEach-Object {
                [ordered]@{
                    key      = $_.key
                    type     = Get-ConfigValue $_ 'fields.issuetype.name' ''
                    status   = Get-ConfigValue $_ 'fields.status.name' ''
                    priority = Get-ConfigValue $_ 'fields.priority.name' ''
                    summary  = Get-ConfigValue $_ 'fields.summary' ''
                }
            })
        if ($subs.Count -eq 0) { Write-Log 'Sin subtareas.' -Level Warn }
        else { $subs | ForEach-Object { [pscustomobject]$_ } | Format-Table -AutoSize | Out-Host }
        [ordered]@{
            key = $i.key; summary = $i.fields.summary; status = $i.fields.status.name; type = $i.fields.issuetype.name
            url = "$($Cfg.BaseUrl)/browse/$($i.key)"; subtasks = $subs
        }
    }
    , @($result)
}

function Get-JiraSubtaskTypeId {
    param($Cfg, [string]$ProjectKey)
    $types = @()
    try {
        $meta = Invoke-JiraApi $Cfg -Path "/rest/api/3/issue/createmeta/$ProjectKey/issuetypes" -Query @{ maxResults = 100 }
        $types = @(Get-ConfigValue $meta 'issueTypes' (Get-ConfigValue $meta 'values' @()))
    }
    catch {
        $types = @(Invoke-JiraApi $Cfg -Path '/rest/api/3/issuetype')
    }
    $subtaskTypes = @($types | Where-Object { $_.subtask -eq $true })
    if ($Cfg.SubtaskIssueType) { $subtaskTypes = @($subtaskTypes | Where-Object { $_.name -eq $Cfg.SubtaskIssueType -or $_.id -eq $Cfg.SubtaskIssueType }) }
    if ($subtaskTypes.Count -eq 0) {
        $wanted = if ($Cfg.SubtaskIssueType) { " llamado '$($Cfg.SubtaskIssueType)'" } else { '' }
        throw "El proyecto $ProjectKey no tiene un tipo de subtarea$wanted disponible."
    }
    $subtaskTypes[0].id
}

# 'me' -> usuario de la sesion, email -> busqueda de usuario, otro valor -> accountId.
function Resolve-JiraAccountId {
    param($Cfg, [string]$User)
    if (-not $User) { return $null }
    if ($User -eq 'me') { return (Get-JiraMyself $Cfg).accountId }
    if ($User -match '@') {
        $found = @(Invoke-JiraApi $Cfg -Path '/rest/api/3/user/search' -Query @{ query = $User })
        if ($found.Count -eq 0) { throw "No se encontro el usuario $User en Jira." }
        return $found[0].accountId
    }
    $User
}

# -SummaryFile: un resumen por linea (permite crear varias subtareas por dev-tool.cmd).
function New-JiraSubtask {
    param($Cfg, [string]$Parent, [string[]]$Summary, [string]$Description, [string]$Assignee, [string]$SummaryFile)
    if (-not $Parent) { throw 'Falta el ticket padre (-Issue).' }
    $Summary = @(@($Summary | Where-Object { $_ -and $_.Trim() }) + $(if ($SummaryFile) { Read-ValueFile $SummaryFile 'resumenes' } else { @() }))
    if ($Summary.Count -eq 0) { throw 'Falta el resumen de la subtarea (-Summary o -SummaryFile).' }

    $p = Get-JiraIssue $Cfg $Parent 'project,issuetype,summary'
    if ($p.fields.issuetype.subtask) { throw "$($p.key) ya es una subtarea; Jira no permite subtareas de subtareas." }
    $projectKey = $p.fields.project.key
    $typeId = Get-JiraSubtaskTypeId $Cfg $projectKey
    $accountId = Resolve-JiraAccountId $Cfg $Assignee

    Write-Log "Creando $($Summary.Count) subtarea(s) en $($p.key) - $($p.fields.summary)" -Level Step
    $created = foreach ($s in $Summary) {
        $fields = @{
            project   = @{ key = $projectKey }
            parent    = @{ key = $p.key }
            issuetype = @{ id = $typeId }
            summary   = $s.Trim()
        }
        if ($Description) { $fields.description = ConvertTo-JiraAdf $Description }
        if ($accountId) { $fields.assignee = @{ accountId = $accountId } }

        $res = Invoke-JiraApi $Cfg -Method POST -Path '/rest/api/3/issue' -Body @{ fields = $fields }
        if ($res) {
            Write-Log "$($res.key) creada: $s  ->  $($Cfg.BaseUrl)/browse/$($res.key)" -Level Ok
            [ordered]@{ key = $res.key; summary = $s.Trim(); url = "$($Cfg.BaseUrl)/browse/$($res.key)" }
        }
    }
    , @($created)
}
