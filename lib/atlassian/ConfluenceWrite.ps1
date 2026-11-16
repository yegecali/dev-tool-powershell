# Confluence: crear, actualizar, publicar y comentar paginas.

function Get-ConfluencePageResult($Cfg, $Page, [string]$Operation) {
    [ordered]@{ operation = $Operation; id = $Page.id; title = $Page.title; version = (Get-ConfigValue $Page 'version.number'); url = (Get-ConfluencePageUrl $Cfg $Page) }
}

function New-ConfluencePage {
    param($Cfg, [string]$Title, [string]$Space, [string]$ParentId, [string]$Storage)
    if (-not $Title) { throw 'Falta el titulo (-Title).' }
    $ParentId = Resolve-ConfluencePageId $(if ($ParentId) { $ParentId } else { $Cfg.DefaultParentId })
    # Hija de una pagina sin -Space: va al espacio del padre
    $spaceId = if ($ParentId -and -not $Space) { (Invoke-JiraApi $Cfg -Path "/wiki/api/v2/pages/$ParentId").spaceId } else { Resolve-ConfluenceSpaceId $Cfg $Space }
    $body = @{
        spaceId = $spaceId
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
    $PageId = if ($PageId) { Resolve-ConfluencePageId $PageId } else { (Get-ConfluencePage $Cfg -Title $Title -Space $Space).id }
    $res = Invoke-JiraApi $Cfg -Method POST -Path '/wiki/api/v2/footer-comments' -Body @{
        pageId = $PageId; body = @{ representation = 'storage'; value = (ConvertTo-ConfluenceStorage $Content) }
    }
    if ($res) {
        Write-Log "Comentario agregado en la pagina $PageId." -Level Ok
        [ordered]@{ pageId = $PageId; commentId = $res.id }
    }
}
