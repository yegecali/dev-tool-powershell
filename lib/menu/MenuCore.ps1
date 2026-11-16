# Base de los menus interactivos: elegir opciones, leer valores y ejecutar acciones sin salir del menu.

function Read-MenuChoice {
    param([string]$Title, [string[]]$Options, [string]$Back = 'Volver')
    while ($true) {
        Write-Host ''
        Write-Host "$(Get-Icon 'Tool') $Title" -ForegroundColor Cyan
        for ($i = 0; $i -lt $Options.Count; $i++) { Write-Host ("  [{0}] {1}" -f ($i + 1), $Options[$i]) }
        Write-Host "  [0] $Back" -ForegroundColor DarkGray
        $raw = Read-Host 'Opcion'
        $n = 0
        if ([int]::TryParse($raw, [ref]$n) -and $n -ge 0 -and $n -le $Options.Count) { return $n }
        Write-Log 'Opcion invalida.' -Level Warn
    }
}

function Read-MenuValue {
    param([string]$Prompt, $Default)
    $label = if ($null -ne $Default -and "$Default" -ne '') { "$Prompt [$Default]" } else { $Prompt }
    $v = Read-Host $label
    if ($v) { $v.Trim() } else { $Default }
}

function Read-MenuYesNo([string]$Prompt) {
    (Read-Host "$Prompt (s/N)") -match '^(s|si|y|yes)$'
}

# Lee lineas hasta una linea vacia.
function Read-MenuMultiline([string]$Prompt) {
    Write-Host "$Prompt (linea vacia para terminar):" -ForegroundColor DarkGray
    $lines = @(while ($true) { $line = Read-Host '>'; if (-not $line) { break }; $line })
    $lines -join "`n"
}

# La cookie de Atlassian vencio: ofrece pegar una nueva en el momento (solo con una persona del otro lado).
function Invoke-CookieRecovery($Ctx, [string]$Product = 'Jira') {
    if ($script:NonInteractive) { return }
    Write-Host ''
    if (-not (Read-MenuYesNo "La cookie de $Product esta desactualizada. Actualizarla ahora?")) {
        Write-Log "Cuando quieras: dev-tool $Product SetCookie -FromClipboard"
        return
    }
    $useClipboard = Read-MenuYesNo 'La copiaste al portapapeles? (No = pegarla aqui, sin mostrarla)'
    $main = if ($Product -eq 'Confluence') { $Ctx.ConfluenceConfigPath } else { $Ctx.JiraConfigPath }
    $other = if ($Product -eq 'Confluence') { $Ctx.JiraConfigPath } else { $Ctx.ConfluenceConfigPath }
    try {
        [void](Update-AtlassianCookie -ConfigPath $main -Product $Product -FromClipboard:$useClipboard -RelatedConfigPaths @($other))
        Write-Log 'Listo: vuelve a ejecutar la accion.' -Level Ok
    }
    catch { Write-ErrorReport $_ 'Actualizar cookie' }
}

# Ejecuta una accion sin que un error saque al usuario del menu.
function Invoke-MenuAction {
    # El parametro no se llama $Action: taparia el $action que usan los bloques del menu
    param([scriptblock]$Body)
    $script:LastFailure = $null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        # Las funciones muestran su salida y ademas devuelven datos (para -Json): aqui se descartan
        $null = & $Body
        Write-Host "$(Get-Icon 'Ok') Listo ($(Format-Duration $sw.Elapsed))" -ForegroundColor Green
    }
    catch {
        Write-ErrorReport $_
        # Cookie vencida dentro del menu de Jira/Confluence: ofrecer actualizarla sin salir
        if ([string]$_.Exception.Data['DevToolCode'] -in 'COOKIE_EXPIRED', 'COOKIE_MISSING') {
            $menuCtx = Get-Variable -Name Ctx -ValueOnly -ErrorAction SilentlyContinue
            if ($menuCtx) { Invoke-CookieRecovery $menuCtx $(if ($_.Exception.Message -like 'Confluence:*') { 'Confluence' } else { 'Jira' }) }
        }
    }
    [void](Read-Host "`nEnter para continuar")
}
