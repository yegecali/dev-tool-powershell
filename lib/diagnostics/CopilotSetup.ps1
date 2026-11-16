# Configuracion de GitHub Copilot (VS Code / IntelliJ) en otro proyecto para que use dev-tool: copia las plantillas
# de copilot\templates (instrucciones, agentes, prompts, skills) a <proyecto>\.github. No copia los scripts: los
# archivos llaman a dev-tool por la ruta de esta maquina ({{DEVTOOL}}). Un manifiesto (.github\dev-tool-copilot.json)
# guarda el hash de cada archivo para no pisar ni borrar los que la persona haya cambiado.

$script:CopilotKinds = @('instructions', 'agents', 'prompts', 'skills')
$script:CopilotManifestName = 'dev-tool-copilot.json'

function Get-CopilotTemplateDir { Join-Path $script:Root 'copilot\templates' }

# Como se invoca dev-tool desde la terminal del IDE: "dev-tool.cmd" si su carpeta esta en el PATH (de usuario o
# de maquina); si no, la ruta completa. Siempre el .cmd: el .ps1 falla con politicas de ejecucion restringidas.
function Get-DevToolCommandText {
    $root = $script:Root.TrimEnd('\')
    $inPath = @(Get-FuturePathEntries | Where-Object { $_.TrimEnd('\') -ieq $root }).Count -gt 0
    if ($inPath) { return 'dev-tool.cmd' }
    $cmd = Join-Path $root 'dev-tool.cmd'
    if ($cmd -match '\s') { "& `"$cmd`"" } else { $cmd }
}

function Get-TextHash([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)) | ForEach-Object { $_.ToString('x2') }) }
    finally { $sha.Dispose() }
}

# Plantillas -> @{ Kind; Rel (ruta dentro de .github); Content (ya con {{DEVTOOL}} reemplazado) }
function Get-CopilotFiles([string[]]$Only, [string]$DevTool) {
    $dir = Get-CopilotTemplateDir
    if (-not (Test-Path $dir)) { throw "No existen las plantillas de Copilot en $dir." }
    foreach ($f in Get-ChildItem $dir -Recurse -File | Sort-Object FullName) {
        $rel = $f.FullName.Substring($dir.Length + 1)
        $kind = $rel.Split('\')[0]
        if ($Only -and $kind -notin $Only) { continue }
        [pscustomobject]@{
            Kind    = $kind
            Rel     = $rel
            Content = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8).Replace('{{DEVTOOL}}', $DevTool)
        }
    }
}

function Resolve-CopilotProject([string]$Path) {
    if (-not $Path) { $Path = (Get-Location).Path }
    if (-not (Test-Path $Path -PathType Container)) { throw (New-UsageError "No existe la carpeta del proyecto: $Path") }
    $full = (Resolve-Path $Path).Path.TrimEnd('\')
    if ($full -ieq $script:Root.TrimEnd('\')) { Write-Log 'Instalando en el propio repositorio de dev-tool.' -Level Warn }
    $full
}

function Read-CopilotManifest([string]$GithubDir) {
    $file = Join-Path $GithubDir $script:CopilotManifestName
    $map = @{}
    if (Test-Path $file) {
        $m = Get-Content $file -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($e in @($m.files)) { if ($e) { $map[[string]$e.path] = [string]$e.sha256 } }
    }
    $map
}

function Save-CopilotManifest([string]$GithubDir, [hashtable]$Files, [string]$DevTool) {
    $file = Join-Path $GithubDir $script:CopilotManifestName
    if ($Files.Count -eq 0) { Remove-Item $file -ErrorAction SilentlyContinue; return }
    $data = [ordered]@{
        generator   = "dev-tool $script:DevToolVersion"
        devtool     = $DevTool
        installedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        note        = 'Archivos instalados por "dev-tool Copilot Install". Para quitarlos: dev-tool Copilot Uninstall.'
        files       = @($Files.Keys | Sort-Object | ForEach-Object { [ordered]@{ path = $_; sha256 = $Files[$_] } })
    }
    [IO.File]::WriteAllText($file, (ConvertTo-Json $data -Depth 5), (New-Object Text.UTF8Encoding $false))
}

function Install-CopilotConfig {
    param([string]$Path, [string[]]$Only, [switch]$Force)
    $project = Resolve-CopilotProject $Path
    $github = Join-Path $project '.github'
    $devtool = Get-DevToolCommandText
    Write-Log "Configurando Copilot en $github" -Level Step
    Write-Log "dev-tool se invocara como: $devtool"
    $manifest = Read-CopilotManifest $github
    $rows = foreach ($f in @(Get-CopilotFiles $Only $devtool)) {
        $dest = Join-Path $github $f.Rel
        $hash = Get-TextHash $f.Content
        $status =
        if (-not (Test-Path $dest)) { 'creado' }
        else {
            $current = Get-TextHash ([IO.File]::ReadAllText($dest, [Text.Encoding]::UTF8))
            if ($current -eq $hash) { 'sin cambios' }
            elseif ($Force) { 'reemplazado' }
            elseif ($manifest.ContainsKey($f.Rel) -and $manifest[$f.Rel] -eq $current) { 'actualizado' }
            elseif ($manifest.ContainsKey($f.Rel)) { 'modificado por ti (usa -Force)' }
            else { 'ya existia (usa -Force)' }
        }
        if ($status -in 'creado', 'reemplazado', 'actualizado') {
            if ($script:DryRun) { $status = "[DRY-RUN] $status" }
            else {
                New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
                [IO.File]::WriteAllText($dest, $f.Content, (New-Object Text.UTF8Encoding $false))
                $manifest[$f.Rel] = $hash
            }
        }
        elseif ($status -eq 'sin cambios') { $manifest[$f.Rel] = $hash }
        [pscustomobject]@{ Tipo = $f.Kind; Archivo = ".github\$($f.Rel)"; Estado = $status }
    }
    $rows = @($rows)
    if (-not $script:DryRun) { Save-CopilotManifest $github $manifest $devtool }
    $rows | Format-Table -AutoSize | Out-Host
    $skipped = @($rows | Where-Object { $_.Estado -like '*usa -Force*' }).Count
    if ($skipped) { Write-Log "$skipped archivo(s) no se tocaron porque ya existian con otro contenido (usa -Force para reemplazarlos)." -Level Warn }
    Write-Log 'Abre el proyecto en VS Code o IntelliJ: chat de Copilot en modo Agent, agentes "dev-tool" y "atlassian", prompts con /.' -Level Ok
    [ordered]@{
        project = $project; github = $github; devtool = $devtool
        files   = @($rows | ForEach-Object { [ordered]@{ kind = $_.Tipo; file = $_.Archivo; status = $_.Estado } })
    }
}

function Get-CopilotConfigStatus {
    param([string]$Path)
    $project = Resolve-CopilotProject $Path
    $github = Join-Path $project '.github'
    $manifest = Read-CopilotManifest $github
    $devtool = Get-DevToolCommandText
    Write-Log "Copilot en $github" -Level Step
    $rows = @(foreach ($f in @(Get-CopilotFiles @() $devtool)) {
            $dest = Join-Path $github $f.Rel
            $status =
            if (-not (Test-Path $dest)) { 'no instalado' }
            else {
                $current = Get-TextHash ([IO.File]::ReadAllText($dest, [Text.Encoding]::UTF8))
                if ($current -eq (Get-TextHash $f.Content)) { 'al dia' }
                elseif (-not $manifest.ContainsKey($f.Rel)) { 'existe un archivo propio del proyecto' }
                elseif ($manifest[$f.Rel] -eq $current) { 'hay version nueva (Install)' }
                else { 'modificado por ti' }
            }
            [pscustomobject]@{ Tipo = $f.Kind; Archivo = ".github\$($f.Rel)"; Estado = $status }
        })
    $rows | Format-Table -AutoSize | Out-Host
    [ordered]@{
        project = $project; installed = ($manifest.Count -gt 0); devtool = $devtool
        files   = @($rows | ForEach-Object { [ordered]@{ kind = $_.Tipo; file = $_.Archivo; status = $_.Estado } })
    }
}

function Uninstall-CopilotConfig {
    param([string]$Path, [switch]$Force)
    $project = Resolve-CopilotProject $Path
    $github = Join-Path $project '.github'
    $manifest = Read-CopilotManifest $github
    Write-Log "Quitando la configuracion de Copilot de dev-tool en $github" -Level Step
    if ($manifest.Count -eq 0) { Write-Log 'No hay nada instalado por dev-tool en este proyecto.' -Level Warn; return , @() }
    $rows = @(foreach ($rel in @($manifest.Keys | Sort-Object)) {
            $dest = Join-Path $github $rel
            $status =
            if (-not (Test-Path $dest)) { 'ya no existia' }
            elseif (-not $Force -and (Get-TextHash ([IO.File]::ReadAllText($dest, [Text.Encoding]::UTF8))) -ne $manifest[$rel]) { 'modificado por ti: se conserva (usa -Force)' }
            elseif ($script:DryRun) { '[DRY-RUN] eliminado' }
            else { Remove-Item $dest -Force; 'eliminado' }
            if ($status -in 'eliminado', 'ya no existia') { $manifest.Remove($rel) }
            [pscustomobject]@{ Archivo = ".github\$rel"; Estado = $status }
        })
    if (-not $script:DryRun) {
        # Carpetas que quedaron vacias (skills\<nombre>, prompts, agents...)
        foreach ($kind in $script:CopilotKinds) {
            $d = Join-Path $github $kind
            if (-not (Test-Path $d)) { continue }
            Get-ChildItem $d -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending |
                Where-Object { -not (Get-ChildItem $_.FullName -Force) } | Remove-Item -Force
            if (-not (Get-ChildItem $d -Force)) { Remove-Item $d -Force }
        }
        Save-CopilotManifest $github $manifest (Get-DevToolCommandText)
    }
    $rows | Format-Table -AutoSize | Out-Host
    , @($rows | ForEach-Object { [ordered]@{ file = $_.Archivo; status = $_.Estado } })
}

$copilotPath = { New-DevToolParam Path -Help 'Carpeta del proyecto (default: la carpeta actual)' }

Register-DevToolCommand 'Copilot' 'Configura GitHub Copilot (VS Code / IntelliJ) en un proyecto para que use dev-tool' -Group 'dev-tool' -Actions @(
    New-DevToolAction 'Install' 'Copia instrucciones, agentes, prompts y skills a <proyecto>\.github (no copia los scripts)' -Effect write -Params @(
        (& $copilotPath)
        New-DevToolParam Only -Type 'string[]' -Values instructions, agents, prompts, skills -Help 'Solo estos tipos (separados por coma)'
        New-DevToolParam Force -Type switch -Help 'Reemplazar archivos que ya existian o que modificaste'
    ) -Examples @('dev-tool Copilot Install -Path C:\repos\mi-servicio', 'dev-tool Copilot Install -Path . -Only skills,prompts') `
        -Run { param($p, $ctx) Install-CopilotConfig $p.Path $p.Only -Force:$p.Force }
    New-DevToolAction 'Status' 'Que esta instalado en un proyecto y si hay version nueva' -Params @(
        (& $copilotPath)
    ) -Run { param($p, $ctx) Get-CopilotConfigStatus $p.Path }
    New-DevToolAction 'Uninstall' 'Quita los archivos que instalo dev-tool (conserva los que modificaste salvo -Force)' -Effect write -Params @(
        (& $copilotPath)
        New-DevToolParam Force -Type switch -Help 'Borrar tambien los que modificaste'
    ) -Run { param($p, $ctx) Uninstall-CopilotConfig $p.Path -Force:$p.Force }
)
