# Confluence: configuracion, espacios, paginas, busqueda y lectura.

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
    $PageId = Resolve-ConfluencePageId $PageId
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

# Id de pagina desde el id o la URL que se copia del navegador:
#   .../wiki/spaces/DEV/pages/123456/Titulo, .../pages/viewpage.action?pageId=123456, .../pages/edit-v2/123456
function Resolve-ConfluencePageId([string]$Ref) {
    if (-not $Ref) { return $Ref }
    $Ref = $Ref.Trim()
    if ($Ref -match '^\d+$') { return $Ref }
    if ($Ref -match '[?&]pageId=(\d+)' -or $Ref -match '/pages/(?:edit-v2/|edit/)?(\d+)(?:[/?#]|$)') { return $Matches[1] }
    throw (New-UsageError "No se reconoce la pagina '$Ref': usa el id o la URL de la pagina (.../pages/<id>/...).")
}

function Get-ConfluencePage {
    param($Cfg, [string]$PageId, [string]$Title, [string]$Space)
    $PageId = Resolve-ConfluencePageId $PageId
    if (-not $PageId) {
        if (-not $Title) { throw 'Indica la pagina con -PageId o -Title.' }
        $found = Find-ConfluencePageByTitle $Cfg $Title $Space
        if (-not $found) { throw "No existe una pagina '$Title' en el espacio $(if ($Space) { $Space } else { $Cfg.DefaultSpace })." }
        $PageId = $found.id
    }
    Invoke-JiraApi $Cfg -Path "/wiki/api/v2/pages/$PageId" -Query @{ 'body-format' = 'storage' }
}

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
