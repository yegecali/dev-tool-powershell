# Comando Confluence.

$confPage = {
    New-DevToolParam PageId -Help 'Id o URL de la pagina'
    New-DevToolParam Title -Help 'Titulo de la pagina (alternativa a -PageId)'
    New-DevToolParam Space -Help 'Clave del espacio (default: defaultSpace)'
}

$confBody = {
    New-DevToolParam InputFile -Help 'Archivo .md (mismo Markdown que Jira: :::info, {status:X|color}, tablas, codigo) o .html/.xml (tal cual)'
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
        New-DevToolParam PageId -Required -Help 'Id o URL de la pagina'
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
        New-DevToolParam ParentId -Help 'Id o URL de la pagina padre (default: defaultParentId); sin -Space usa el espacio del padre'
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
        New-DevToolParam ParentId -Help 'Id o URL de la pagina padre'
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
