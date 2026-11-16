# Confluence Cloud: leer paginas/espacios/busquedas y publicar documentacion (Markdown -> storage format).
# Reutiliza la capa HTTP y la autenticacion por cookie de Jira.ps1 (mismo sitio atlassian.net).

$script:ConfluenceSpaceIds = @{}

function Get-ConfluenceConfig {
    param([Parameter(Mandatory)][string]$Path, [switch]$AllowMissingCookie)
    $cfg = Get-JiraConfig $Path 'Confluence' -AllowMissingCookie:$AllowMissingCookie
    $json = Read-JsonFile $Path
    $configDir = Split-Path (Resolve-Path $Path).Path -Parent
    # Acepta baseUrl con o sin /wiki
    $cfg.BaseUrl = $cfg.BaseUrl -replace '/wiki$', ''
    $documents = @(foreach ($d in @(Get-ConfigValue $json 'documents' @())) {
            $file = Resolve-ConfigPath (Get-ConfigValue $d 'file') $configDir
            if (-not $file) { continue }
            [pscustomobject]@{
                File     = $file
                Title    = Get-ConfigValue $d 'title' ([IO.Path]::GetFileNameWithoutExtension($file))
                Space    = Get-ConfigValue $d 'space'
                ParentId = Get-ConfigValue $d 'parentId'
            }
        })
    $cfg | Add-Member -NotePropertyMembers @{
        DefaultSpace    = Get-ConfigValue $json 'defaultSpace'
        DefaultParentId = Get-ConfigValue $json 'defaultParentId'
        OutputDir       = Resolve-ConfigPath (Get-ConfigValue $json 'outputDir' 'confluence-export') $configDir
        Documents       = $documents
    } -PassThru
}

function Get-ConfluencePageUrl($Cfg, $Page) {
    $webui = Get-ConfigValue $Page '_links.webui'
    if ($webui) { "$($Cfg.BaseUrl)/wiki$webui" } else { "$($Cfg.BaseUrl)/wiki/pages/viewpage.action?pageId=$($Page.id)" }
}

# Recorre la paginacion de la API v2 (_links.next).
function Get-ConfluencePaged {
    param($Cfg, [string]$Path, [hashtable]$Query, [int]$Max = 250)
    $items = New-Object System.Collections.Generic.List[object]
    $res = Invoke-JiraApi $Cfg -Path $Path -Query $Query
    while ($true) {
        foreach ($r in @(Get-ConfigValue $res 'results' @())) { $items.Add($r) }
        $next = Get-ConfigValue $res '_links.next'
        if (-not $next -or $items.Count -ge $Max) { break }
        $res = Invoke-JiraApi $Cfg -Path $next
    }
    $items.ToArray()
}

function Show-ConfluenceMyself {
    param($Cfg)
    Write-Log "Verificando sesion en $($Cfg.BaseUrl)/wiki" -Level Step
    $me = Invoke-JiraApi $Cfg -Path '/wiki/rest/api/user/current'
    $mail = Get-ConfigValue $me 'email' '(oculto)'
    Write-Log "Conectado como $($me.displayName) <$mail> (accountId $(Get-ConfigValue $me 'accountId' '?'))" -Level Ok
    [ordered]@{ displayName = $me.displayName; email = $mail; accountId = (Get-ConfigValue $me 'accountId'); site = "$($Cfg.BaseUrl)/wiki" }
}

# Muestra filas como tabla y las devuelve como datos (para el JSON).
function Write-RowsAndReturn([object[]]$Rows) {
    if ($Rows.Count) { $Rows | ForEach-Object { [pscustomobject]$_ } | Format-Table -AutoSize | Out-Host }
    , @($Rows)
}

function Resolve-ConfluenceSpaceId {
    param($Cfg, [string]$Space)
    if (-not $Space) { $Space = $Cfg.DefaultSpace }
    if (-not $Space) { throw "Falta el espacio (-Space) o 'defaultSpace' en confluence.json." }
    if ($Space -match '^\d+$') { return $Space }
    if (-not $script:ConfluenceSpaceIds.ContainsKey($Space)) {
        $res = @(Get-ConfigValue (Invoke-JiraApi $Cfg -Path '/wiki/api/v2/spaces' -Query @{ keys = $Space }) 'results' @())
        if ($res.Count -eq 0) { throw "No existe el espacio '$Space' (o no tienes acceso)." }
        $script:ConfluenceSpaceIds[$Space] = $res[0].id
    }
    $script:ConfluenceSpaceIds[$Space]
}

function Show-ConfluenceSpaces {
    param($Cfg)
    Write-Log 'Espacios de Confluence' -Level Step
    Write-RowsAndReturn @(Get-ConfluencePaged $Cfg '/wiki/api/v2/spaces' @{ limit = 100; sort = 'name' } | ForEach-Object {
            [ordered]@{ key = $_.key; name = $_.name; type = (Get-ConfigValue $_ 'type' ''); id = $_.id }
        })
}

function Show-ConfluencePages {
    param($Cfg, [string]$Space)
    $spaceId = Resolve-ConfluenceSpaceId $Cfg $Space
    Write-Log "Paginas del espacio $(if ($Space) { $Space } else { $Cfg.DefaultSpace })" -Level Step
    Write-RowsAndReturn @(Get-ConfluencePaged $Cfg "/wiki/api/v2/spaces/$spaceId/pages" @{ limit = 100; sort = 'title'; status = 'current' } | ForEach-Object {
            [ordered]@{ id = $_.id; title = $_.title; parentId = (Get-ConfigValue $_ 'parentId' '') }
        })
}

function Show-ConfluenceChildren {
    param($Cfg, [string]$PageId)
    if (-not $PageId) { throw 'Falta la pagina (-PageId).' }
    Write-Log "Paginas hijas de $PageId" -Level Step
    $children = @(Get-ConfluencePaged $Cfg "/wiki/api/v2/pages/$PageId/children" @{ limit = 100 })
    if ($children.Count -eq 0) { Write-Log 'No tiene paginas hijas.' -Level Warn; return , @() }
    Write-RowsAndReturn @($children | ForEach-Object { [ordered]@{ id = $_.id; title = $_.title } })
}

# Texto libre -> CQL "text ~"; si ya parece CQL (tiene = o ~) se usa tal cual.
function Search-Confluence {
    param($Cfg, [string]$Search, [string]$Space)
    if (-not $Search) { throw 'Falta el texto a buscar (-Search).' }
    $cql = if ($Search -match '[=~]') { $Search } else { "type = page AND text ~ `"$($Search -replace '"', '\"')`"" }
    if ($Space) { $cql = "space = `"$Space`" AND ($cql)" }
    Write-Log "Buscando: $cql" -Level Step
    $res = Invoke-JiraApi $Cfg -Path '/wiki/rest/api/search' -Query @{ cql = $cql; limit = 50 }
    $results = @(Get-ConfigValue $res 'results' @())
    if ($results.Count -eq 0) { Write-Log 'Sin resultados.' -Level Warn; return , @() }
    Write-RowsAndReturn @($results | ForEach-Object {
            [ordered]@{
                id    = (Get-ConfigValue $_ 'content.id' '')
                title = (Get-ConfigValue $_ 'title' (Get-ConfigValue $_ 'content.title' ''))
                space = (Get-ConfigValue $_ 'resultGlobalContainer.title' '')
                url   = "$($Cfg.BaseUrl)/wiki$(Get-ConfigValue $_ 'url' '')"
            }
        })
}

function Find-ConfluencePageByTitle {
    param($Cfg, [string]$Title, [string]$Space)
    $spaceId = Resolve-ConfluenceSpaceId $Cfg $Space
    $res = @(Get-ConfigValue (Invoke-JiraApi $Cfg -Path '/wiki/api/v2/pages' -Query @{ title = $Title; 'space-id' = $spaceId; status = 'current' }) 'results' @())
    if ($res.Count -gt 0) { $res[0] }
}

function Get-ConfluencePage {
    param($Cfg, [string]$PageId, [string]$Title, [string]$Space)
    if (-not $PageId) {
        if (-not $Title) { throw 'Indica la pagina con -PageId o -Title.' }
        $found = Find-ConfluencePageByTitle $Cfg $Title $Space
        if (-not $found) { throw "No existe una pagina '$Title' en el espacio $(if ($Space) { $Space } else { $Cfg.DefaultSpace })." }
        $PageId = $found.id
    }
    Invoke-JiraApi $Cfg -Path "/wiki/api/v2/pages/$PageId" -Query @{ 'body-format' = 'storage' }
}

# ---------- Conversion Markdown <-> storage format ----------

function ConvertTo-StorageInline([string]$Text) {
    $codes = New-Object System.Collections.Generic.List[string]
    # Protege `codigo` para no aplicar formato dentro
    $Text = [regex]::Replace($Text, '`([^`]+)`', { param($m) $codes.Add($m.Groups[1].Value); "@@CODE$($codes.Count - 1)@@" })
    $Text = [System.Net.WebUtility]::HtmlEncode($Text)
    $Text = [regex]::Replace($Text, '\[([^\]]+)\]\(([^)\s]+)\)', '<a href="$2">$1</a>')
    $Text = [regex]::Replace($Text, '\*\*(.+?)\*\*', '<strong>$1</strong>')
    $Text = [regex]::Replace($Text, '(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])', '<em>$1</em>')
    $Text = [regex]::Replace($Text, '@@CODE(\d+)@@', { param($m) '<code>' + [System.Net.WebUtility]::HtmlEncode($codes[[int]$m.Groups[1].Value]) + '</code>' })
    $Text
}

function ConvertTo-ConfluenceStorage {
    param([string]$Markdown)
    $languages = @{ ps1 = 'powershell'; pwsh = 'powershell'; powershell = 'powershell'; sh = 'bash'; bash = 'bash'; shell = 'bash'
        json = 'js'; js = 'js'; javascript = 'js'; ts = 'js'; java = 'java'; sql = 'sql'; xml = 'xml'; html = 'xml'; yaml = 'yaml'; yml = 'yaml'
        python = 'py'; py = 'py'; cs = 'csharp'; csharp = 'csharp'; properties = 'text'; text = 'text' }
    $out = New-Object System.Text.StringBuilder
    $lines = @(($Markdown -replace "`r`n", "`n") -split "`n")
    $para = New-Object System.Collections.Generic.List[string]
    $list = $null   # 'ul' | 'ol'
    $flushPara = { if ($para.Count) { [void]$out.Append('<p>' + (ConvertTo-StorageInline ($para -join ' ')) + '</p>'); $para.Clear() } }
    $closeList = { if ($list) { [void]$out.Append("</$list>"); Set-Variable -Name list -Value $null -Scope 1 } }

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line -match '^\s*```\s*([\w+-]*)\s*$') {
            & $flushPara; & $closeList
            $lang = $Matches[1].ToLowerInvariant()
            $code = New-Object System.Collections.Generic.List[string]
            for ($i++; $i -lt $lines.Count -and $lines[$i] -notmatch '^\s*```\s*$'; $i++) { $code.Add($lines[$i]) }
            $langParam = if ($languages.ContainsKey($lang)) { "<ac:parameter ac:name=`"language`">$($languages[$lang])</ac:parameter>" } else { '' }
            $body = ($code -join "`n") -replace ']]>', ']]]]><![CDATA[>'
            [void]$out.Append("<ac:structured-macro ac:name=`"code`">$langParam<ac:plain-text-body><![CDATA[$body]]></ac:plain-text-body></ac:structured-macro>")
            continue
        }
        if ($line -match '^\s*$') { & $flushPara; & $closeList; continue }
        if ($line -match '^(#{1,6})\s+(.+?)\s*#*\s*$') {
            & $flushPara; & $closeList
            $n = $Matches[1].Length
            [void]$out.Append("<h$n>$(ConvertTo-StorageInline $Matches[2])</h$n>")
            continue
        }
        if ($line -match '^\s*(-{3,}|\*{3,}|_{3,})\s*$') { & $flushPara; & $closeList; [void]$out.Append('<hr />'); continue }
        if ($line -match '^\s*\|') {
            & $flushPara; & $closeList
            $rows = New-Object System.Collections.Generic.List[string]
            for (; $i -lt $lines.Count -and $lines[$i] -match '^\s*\|'; $i++) { $rows.Add($lines[$i]) }
            $i--
            [void]$out.Append('<table><tbody>')
            $header = $rows.Count -gt 1 -and $rows[1] -match '^\s*\|?\s*:?-{2,}'
            for ($r = 0; $r -lt $rows.Count; $r++) {
                if ($header -and $r -eq 1) { continue }
                $cells = @(($rows[$r].Trim() -replace '^\||\|$', '') -split '(?<!\\)\|')
                $tag = if ($header -and $r -eq 0) { 'th' } else { 'td' }
                [void]$out.Append('<tr>' + (($cells | ForEach-Object { "<$tag>$(ConvertTo-StorageInline ($_.Trim() -replace '\\\|', '|'))</$tag>" }) -join '') + '</tr>')
            }
            [void]$out.Append('</tbody></table>')
            continue
        }
        if ($line -match '^\s*>\s?(.*)$') { & $flushPara; & $closeList; [void]$out.Append("<blockquote><p>$(ConvertTo-StorageInline $Matches[1])</p></blockquote>"); continue }
        if ($line -match '^\s*([-*+]|\d+[.)])\s+(.*)$') {
            & $flushPara
            # Guardar los grupos antes del siguiente -match, que sobrescribe $Matches
            $marker, $item = $Matches[1], $Matches[2]
            $type = if ($marker -match '\d') { 'ol' } else { 'ul' }
            if ($list -ne $type) { & $closeList; [void]$out.Append("<$type>"); $list = $type }
            [void]$out.Append("<li>$(ConvertTo-StorageInline $item)</li>")
            continue
        }
        & $closeList
        $para.Add($line.Trim())
    }
    & $flushPara; & $closeList
    $out.ToString()
}

# Storage format -> texto tipo Markdown para leer en consola o guardar como .md
function ConvertFrom-ConfluenceStorage {
    param([string]$Storage)
    $t = $Storage
    $t = [regex]::Replace($t, '(?s)<ac:structured-macro ac:name="code"[^>]*>.*?<ac:plain-text-body><!\[CDATA\[(.*?)\]\]></ac:plain-text-body>\s*</ac:structured-macro>', { param($m) "`n``````n$($m.Groups[1].Value)`n``````n" })
    $t = [regex]::Replace($t, '<h([1-6])[^>]*>(.*?)</h\1>', { param($m) "`n" + ('#' * [int]$m.Groups[1].Value) + ' ' + $m.Groups[2].Value + "`n" })
    $t = $t -replace '<li[^>]*>', "`n- " -replace '</(ul|ol)>', "`n"
    $t = $t -replace '</t[hd]>\s*<t[hd][^>]*>', ' | ' -replace '<tr[^>]*>\s*<t[hd][^>]*>', "`n| " -replace '</t[hd]>\s*</tr>', ' |'
    $t = $t -replace '<br\s*/?>', "`n" -replace '</p>', "`n" -replace '<hr\s*/?>', "`n---`n"
    $t = $t -replace '</?(strong|b)>', '**' -replace '</?(em|i)>', '*' -replace '</?code>', '`'
    $t = [regex]::Replace($t, '<a [^>]*href="([^"]+)"[^>]*>(.*?)</a>', '[$2]($1)')
    $t = $t -replace '<[^>]+>', ''
    $t = [System.Net.WebUtility]::HtmlDecode($t)
    ($t -replace "`n{3,}", "`n`n").Trim()
}

function Get-ConfluenceBodyFromInput {
    param([string]$InputFile, [string]$Content)
    if ($InputFile) {
        if (-not (Test-Path $InputFile)) { throw "No existe el archivo: $InputFile" }
        $raw = Get-Content $InputFile -Raw -Encoding UTF8
        $ext = [IO.Path]::GetExtension($InputFile).ToLowerInvariant()
        if ($ext -in @('.html', '.htm', '.xml')) { return $raw }
        return ConvertTo-ConfluenceStorage $raw
    }
    if ($Content) { return ConvertTo-ConfluenceStorage $Content }
    throw 'Falta el contenido (-InputFile con un .md/.txt/.html o -Content).'
}

# ---------- Lectura ----------

function Read-ConfluencePage {
    param($Cfg, [string]$PageId, [string]$Title, [string]$Space, [string]$OutFile, [switch]$Raw)
    $page = Get-ConfluencePage $Cfg $PageId $Title $Space
    $storage = Get-ConfigValue $page 'body.storage.value' ''
    Write-Log "$($page.title)  (id $($page.id), version $(Get-ConfigValue $page 'version.number' '?'))" -Level Step
    Write-Log (Get-ConfluencePageUrl $Cfg $page)
    $text = if ($Raw) { $storage } else { ConvertFrom-ConfluenceStorage $storage }
    $result = [ordered]@{
        id = $page.id; title = $page.title; version = (Get-ConfigValue $page 'version.number'); url = (Get-ConfluencePageUrl $Cfg $page)
        format = $(if ($Raw) { 'storage' } else { 'markdown' }); file = $null; content = $text
    }

    if ($OutFile) {
        if ($OutFile -eq 'auto') {
            $safe = ($page.title -replace '[\\/:*?"<>|]', '_').Trim()
            $OutFile = Join-Path $Cfg.OutputDir "$safe.$(if ($Raw) { 'html' } else { 'md' })"
        }
        New-Item -ItemType Directory -Force (Split-Path $OutFile -Parent) | Out-Null
        $header = if ($Raw) { '' } else { "<!-- Fuente: $(Get-ConfluencePageUrl $Cfg $page) -->`n# $($page.title)`n`n" }
        [IO.File]::WriteAllText($OutFile, $header + $text, (New-Object Text.UTF8Encoding $false))
        Write-Log "Guardado en $OutFile" -Level Ok
        $result.file = $OutFile
        return $result
    }
    Write-Host ''
    $text | Out-Host
    $result
}

function Get-ConfluencePageResult($Cfg, $Page, [string]$Operation) {
    [ordered]@{ operation = $Operation; id = $Page.id; title = $Page.title; version = (Get-ConfigValue $Page 'version.number'); url = (Get-ConfluencePageUrl $Cfg $Page) }
}

# ---------- Escritura ----------

function New-ConfluencePage {
    param($Cfg, [string]$Title, [string]$Space, [string]$ParentId, [string]$Storage)
    if (-not $Title) { throw 'Falta el titulo (-Title).' }
    if (-not $ParentId) { $ParentId = $Cfg.DefaultParentId }
    $body = @{
        spaceId = (Resolve-ConfluenceSpaceId $Cfg $Space)
        status  = 'current'
        title   = $Title
        body    = @{ representation = 'storage'; value = $Storage }
    }
    if ($ParentId) { $body.parentId = $ParentId }
    $page = Invoke-JiraApi $Cfg -Method POST -Path '/wiki/api/v2/pages' -Body $body
    if ($page) {
        Write-Log "Pagina creada: $Title  ->  $(Get-ConfluencePageUrl $Cfg $page)" -Level Ok
        Get-ConfluencePageResult $Cfg $page 'created'
    }
}

function Update-ConfluencePage {
    param($Cfg, $Page, [string]$Storage, [switch]$Append, [string]$NewTitle, [string]$VersionMessage = 'Actualizado desde scripts-ps1')
    if (-not (Get-ConfigValue $Page 'body.storage.value')) {
        $Page = Invoke-JiraApi $Cfg -Path "/wiki/api/v2/pages/$($Page.id)" -Query @{ 'body-format' = 'storage' }
    }
    $value = if ($Append) { (Get-ConfigValue $Page 'body.storage.value' '') + $Storage } else { $Storage }
    $body = @{
        id      = $Page.id
        status  = 'current'
        title   = $(if ($NewTitle) { $NewTitle } else { $Page.title })
        body    = @{ representation = 'storage'; value = $value }
        version = @{ number = [int]$Page.version.number + 1; message = $VersionMessage }
    }
    $updated = Invoke-JiraApi $Cfg -Method PUT -Path "/wiki/api/v2/pages/$($Page.id)" -Body $body
    $modo = if ($Append) { 'contenido agregado al final' } else { 'contenido reemplazado' }
    if ($updated) {
        Write-Log "Pagina actualizada ($modo, version $($body.version.number)): $(Get-ConfluencePageUrl $Cfg $updated)" -Level Ok
        Get-ConfluencePageResult $Cfg $updated $(if ($Append) { 'appended' } else { 'updated' })
    }
}

# Crea la pagina si no existe (por titulo en el espacio) o la reemplaza si ya existe.
function Publish-ConfluenceDocument {
    param($Cfg, [string]$InputFile, [string]$Content, [string]$Title, [string]$Space, [string]$ParentId, [switch]$Append)
    if (-not $Title -and $InputFile) { $Title = [IO.Path]::GetFileNameWithoutExtension($InputFile) }
    if (-not $Title) { throw 'Falta el titulo (-Title).' }
    $storage = Get-ConfluenceBodyFromInput $InputFile $Content
    $existing = Find-ConfluencePageByTitle $Cfg $Title $Space
    if ($existing) {
        Write-Log "Actualizando '$Title' (id $($existing.id))" -Level Step
        Update-ConfluencePage $Cfg $existing $storage -Append:$Append
    }
    else {
        Write-Log "Creando '$Title'" -Level Step
        New-ConfluencePage $Cfg $Title $Space $ParentId $storage
    }
}

# Publica todos los documentos de confluence.json -> documents.
function Publish-ConfluenceDocuments {
    param($Cfg)
    if ($Cfg.Documents.Count -eq 0) { Write-Log "confluence.json no tiene 'documents'." -Level Warn; return }
    $failed = @()
    $published = foreach ($d in $Cfg.Documents) {
        try { Publish-ConfluenceDocument $Cfg -InputFile $d.File -Title $d.Title -Space $d.Space -ParentId $d.ParentId }
        catch { Write-Log "$($d.Title): $($_.Exception.Message)" -Level Error; $failed += $d.Title }
    }
    if ($failed) { throw "No se pudieron publicar: $($failed -join ', ')" }
    , @($published)
}

function Add-ConfluenceComment {
    param($Cfg, [string]$PageId, [string]$Title, [string]$Space, [string]$Content)
    if (-not $Content) { throw 'Falta el comentario (-Content).' }
    if (-not $PageId) { $PageId = (Get-ConfluencePage $Cfg -Title $Title -Space $Space).id }
    $res = Invoke-JiraApi $Cfg -Method POST -Path '/wiki/api/v2/footer-comments' -Body @{
        pageId = $PageId; body = @{ representation = 'storage'; value = (ConvertTo-ConfluenceStorage $Content) }
    }
    if ($res) {
        Write-Log "Comentario agregado en la pagina $PageId." -Level Ok
        [ordered]@{ pageId = $PageId; commentId = $res.id }
    }
}

# ---------- Registro de comandos ----------

$confPage = {
    New-DevToolParam PageId -Help 'Id de la pagina'
    New-DevToolParam Title -Help 'Titulo de la pagina (alternativa a -PageId)'
    New-DevToolParam Space -Help 'Clave del espacio (default: defaultSpace)'
}
$confBody = {
    New-DevToolParam InputFile -Help 'Archivo .md (se convierte) o .html/.xml (tal cual)'
    New-DevToolParam Content -Help 'Contenido en Markdown'
}
Register-DevToolCommand 'Confluence' 'Confluence Cloud: leer, buscar y publicar documentacion' -Group 'Atlassian' -Menu { Show-ConfluenceMenu $ctx } -Actions @(
    New-DevToolAction 'Me' 'Verifica la sesion (cookie)' `
        -Run { param($p, $ctx) Show-ConfluenceMyself (Get-ConfluenceConfig $ctx.ConfluenceConfigPath) }
    (New-CookieActions 'Confluence')
    New-DevToolAction 'Spaces' 'Lista los espacios' `
        -Run { param($p, $ctx) Show-ConfluenceSpaces (Get-ConfluenceConfig $ctx.ConfluenceConfigPath) }
    New-DevToolAction 'Pages' 'Paginas de un espacio' -Params @(
        New-DevToolParam Space -Help 'Clave del espacio (default: defaultSpace)'
    ) -Run { param($p, $ctx) Show-ConfluencePages (Get-ConfluenceConfig $ctx.ConfluenceConfigPath) $p.Space }
    New-DevToolAction 'Children' 'Paginas hijas' -Params @(
        New-DevToolParam PageId -Required -Help 'Id de la pagina'
    ) -Run { param($p, $ctx) Show-ConfluenceChildren (Get-ConfluenceConfig $ctx.ConfluenceConfigPath) $p.PageId }
    New-DevToolAction 'Search' 'Busca paginas (texto libre o CQL si contiene = o ~)' -Params @(
        New-DevToolParam Search -Required -Help 'Texto o CQL'
        New-DevToolParam Space -Help 'Limitar a un espacio'
    ) -Run { param($p, $ctx) Search-Confluence (Get-ConfluenceConfig $ctx.ConfluenceConfigPath) $p.Search $p.Space }
    New-DevToolAction 'Read' 'Lee una pagina como Markdown (data.content)' -Params @(
        (& $confPage)
        New-DevToolParam OutFile -Help 'Guardar en archivo (o "auto" = outputDir)'
        New-DevToolParam Raw -Type switch -Help 'Formato Confluence (storage) en vez de Markdown'
    ) -Run { param($p, $ctx) Read-ConfluencePage (Get-ConfluenceConfig $ctx.ConfluenceConfigPath) $p.PageId $p.Title $p.Space $p.OutFile -Raw:$p.Raw }
    New-DevToolAction 'Create' 'Crea una pagina' -Effect write -Params @(
        New-DevToolParam Title -Required -Help 'Titulo'
        New-DevToolParam Space -Help 'Clave del espacio (default: defaultSpace)'
        New-DevToolParam ParentId -Help 'Pagina padre (default: defaultParentId)'
        (& $confBody)
    ) -Run {
        param($p, $ctx)
        $cfg = Get-ConfluenceConfig $ctx.ConfluenceConfigPath
        New-ConfluencePage $cfg $p.Title $p.Space $p.ParentId (Get-ConfluenceBodyFromInput $p.InputFile $p.Content)
    }
    New-DevToolAction 'Update' 'Reemplaza el contenido de una pagina (o agrega al final con -Append)' -Effect write -Params @(
        (& $confPage); (& $confBody)
        New-DevToolParam Append -Type switch -Help 'Agregar al final en vez de reemplazar'
    ) -Run {
        param($p, $ctx)
        $cfg = Get-ConfluenceConfig $ctx.ConfluenceConfigPath
        Update-ConfluencePage $cfg (Get-ConfluencePage $cfg $p.PageId $p.Title $p.Space) (Get-ConfluenceBodyFromInput $p.InputFile $p.Content) -Append:$p.Append
    }
    New-DevToolAction 'Publish' 'Crea o reemplaza una pagina por titulo; sin -InputFile/-Content publica los "documents" de confluence.json' -Effect write -Params @(
        (& $confBody)
        New-DevToolParam Title -Help 'Titulo (default: nombre del archivo)'
        New-DevToolParam Space -Help 'Clave del espacio (default: defaultSpace)'
        New-DevToolParam ParentId -Help 'Pagina padre'
        New-DevToolParam Append -Type switch -Help 'Si existe, agregar al final'
    ) -Run {
        param($p, $ctx)
        $cfg = Get-ConfluenceConfig $ctx.ConfluenceConfigPath
        if ($p.InputFile -or $p.Content) { Publish-ConfluenceDocument $cfg $p.InputFile $p.Content $p.Title $p.Space $p.ParentId -Append:$p.Append }
        else { Publish-ConfluenceDocuments $cfg }
    }
    New-DevToolAction 'Comment' 'Agrega un comentario a una pagina' -Effect write -Params @(
        (& $confPage)
        New-DevToolParam Content -Required -Help 'Comentario en Markdown'
    ) -Run { param($p, $ctx) Add-ConfluenceComment (Get-ConfluenceConfig $ctx.ConfluenceConfigPath) $p.PageId $p.Title $p.Space $p.Content }
)
