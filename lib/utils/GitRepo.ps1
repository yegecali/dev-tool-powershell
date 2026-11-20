# Comando Git: bajar un archivo de un repo, ver un commit o los cambios desde un PR/commit/rama.
# Repos locales (ya clonados) via git; repos de GitHub no clonados (owner/repo o URL) via "gh api" solo para File.

function Resolve-GitRepo([string]$Repo) {
    $path = if ($Repo) { $Repo } else { (Get-Location).Path }
    if (-not (Test-Path $path -PathType Container)) { return $null }
    $r = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $path, 'rev-parse', '--show-toplevel') -Silent -AllowFailure
    if ($r.ExitCode -ne 0) { throw "No es un repositorio git: $path" }
    ($r.Output | Select-Object -Last 1).Trim()
}

function Get-GitHubSlug([string]$Repo) {
    if ($Repo -match '^(?:https?://github\.com/)?([\w.-]+/[\w.-]+?)(?:\.git)?/?$') { return $Matches[1] }
    $null
}

function Invoke-GitGetFile {
    param([string]$FilePath, [string]$OutFile, [string]$Repo, [string]$Ref)
    if (-not $FilePath) { throw (New-UsageError 'Falta -FilePath <ruta dentro del repositorio>.') }
    if (-not $OutFile) { throw (New-UsageError 'Falta -OutFile <destino>.') }
    $ref = if ($Ref) { $Ref } else { 'HEAD' }

    $looksLocal = (-not $Repo) -or (Test-Path $Repo -PathType Container)
    if ($looksLocal) {
        $root = Resolve-GitRepo $Repo
        $gitPath = $FilePath.Replace('\', '/')
        Write-Log "Leyendo $gitPath@$ref en $root" -Level Step
        $r = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $root, 'show', "${ref}:${gitPath}") -AllowFailure
        if ($r.ExitCode -ne 0) {
            throw "No se encontro '$FilePath' en '$ref' ($root). $((@($r.Output) | Select-Object -Last 5) -join ' | ')"
        }
        $content = $r.Output -join "`n"
        if ($script:DryRun) {
            Write-Log "[DRY-RUN] Se guardaria en $OutFile ($($content.Length) caracteres)" -Level Ok
            return [ordered]@{ source = $root; ref = $ref; path = $FilePath; outFile = $OutFile; dryRun = $true }
        }
        [IO.File]::WriteAllText($OutFile, $content, (New-Object Text.UTF8Encoding $false))
        Write-Log "Guardado en $OutFile" -Level Ok
        return [ordered]@{ source = $root; ref = $ref; path = $FilePath; outFile = $OutFile; bytes = (Get-Item $OutFile).Length }
    }

    $slug = Get-GitHubSlug $Repo
    if (-not $slug) {
        throw (New-UsageError "No se entiende -Repo '$Repo': usa una ruta local a un repo git, o 'owner/repo' / una URL de GitHub.")
    }
    $apiPath = "repos/$slug/contents/$($FilePath.Replace('\', '/'))"
    Write-Log "Descargando $FilePath@$ref de GitHub $slug (gh api)" -Level Step
    if ($script:DryRun) {
        Write-Log "[DRY-RUN] Se descargaria $apiPath (ref=$ref) -> $OutFile" -Level Ok
        return [ordered]@{ source = $slug; ref = $ref; path = $FilePath; outFile = $OutFile; dryRun = $true }
    }
    $r = Invoke-Native -FilePath 'gh' -ArgumentList @('api', $apiPath, '-H', 'Accept: application/vnd.github.raw', '-F', "ref=$ref")
    if ($r.ExitCode -ne 0) {
        throw "No se pudo descargar '$FilePath' de '$slug' ($ref). $((@($r.Output) | Select-Object -Last 5) -join ' | ')"
    }
    [IO.File]::WriteAllText($OutFile, ($r.Output -join "`n"), (New-Object Text.UTF8Encoding $false))
    Write-Log "Guardado en $OutFile" -Level Ok
    [ordered]@{ source = $slug; ref = $ref; path = $FilePath; outFile = $OutFile; bytes = (Get-Item $OutFile).Length }
}

function Invoke-GitShowCommit {
    param([string]$Commit, [string]$Repo, [switch]$Stat, [string]$File)
    if (-not $Commit) { throw (New-UsageError 'Falta -Commit <sha|rama|tag>.') }
    $root = Resolve-GitRepo $Repo
    if (-not $root) { throw (New-UsageError "No se encontro un repositorio git en $(if ($Repo) { $Repo } else { (Get-Location).Path }).") }
    Write-Log "Commit $Commit en $root" -Level Step

    $meta = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $root, 'show', '-s', '--format=%H%n%an <%ae>%n%aI%n%s%n%b', $Commit) -AllowFailure
    if ($meta.ExitCode -ne 0) { throw "No existe el commit '$Commit' en $root." }
    $lines = @($meta.Output)
    $hash, $author, $date, $subject = $lines[0], $lines[1], $lines[2], $lines[3]
    $body = (@($lines | Select-Object -Skip 4) -join "`n").Trim()

    $filesOut = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $root, 'show', '--stat', '--format=', $Commit) -Silent
    $filesChanged = @($filesOut.Output | Where-Object { $_.Trim() -and $_ -notmatch '^\s*\d+ files? changed' })

    $diffArgs = @('-C', $root, 'show', '--format=', $Commit)
    if ($File) { $diffArgs += @('--', $File) }
    $diff = $null
    if (-not $Stat) {
        $diffOut = Invoke-Native -FilePath 'git' -ArgumentList $diffArgs -Silent
        $diff = $diffOut.Output -join "`n"
    }

    [ordered]@{ commit = $hash; author = $author; date = $date; subject = $subject; body = $body; filesChanged = $filesChanged; diff = $diff }
}

function Get-GitDefaultBranch([string]$Root) {
    foreach ($b in 'main', 'master') {
        $r = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $Root, 'rev-parse', '--verify', $b) -Silent -AllowFailure
        if ($r.ExitCode -eq 0) { return $b }
    }
    $r = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $Root, 'rev-parse', '--abbrev-ref', 'HEAD') -Silent
    ($r.Output | Select-Object -Last 1).Trim()
}

function Invoke-GitChangesSince {
    param([string]$Since, [string]$Repo, [string]$Base, [switch]$Stat)
    $root = Resolve-GitRepo $Repo
    if (-not $root) { throw (New-UsageError "No se encontro un repositorio git en $(if ($Repo) { $Repo } else { (Get-Location).Path }).") }
    $base = if ($Base) { $Base } else { Get-GitDefaultBranch $root }

    $since = $Since
    if (-not $since) {
        Write-Log "Buscando el ultimo merge (PR) en $base" -Level Step
        $r = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $root, 'log', '--merges', '--first-parent', '-n', '1', '--format=%H', $base) -AllowFailure
        if ($r.ExitCode -ne 0 -or -not @($r.Output | Where-Object { $_.Trim() })) {
            throw "No se encontro ningun merge (PR) en '$base'; indica -Since <commit|rama|tag>."
        }
        $since = ($r.Output | Select-Object -Last 1).Trim()
    }
    $verify = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $root, 'rev-parse', '--verify', $since) -Silent -AllowFailure
    if ($verify.ExitCode -ne 0) { throw "No existe la referencia '$since' en $root." }
    $sinceHash = ($verify.Output | Select-Object -Last 1).Trim()
    Write-Log "Cambios desde $since ($sinceHash) hasta HEAD" -Level Step

    $logR = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $root, 'log', '--format=%H|%an|%aI|%s', "$sinceHash..HEAD") -Silent
    $commits = @($logR.Output | Where-Object { $_.Trim() } | ForEach-Object {
            $parts = $_.Split('|', 4)
            [ordered]@{ commit = $parts[0]; author = $parts[1]; date = $parts[2]; subject = $parts[3] }
        })
    $statR = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $root, 'diff', '--stat', "$sinceHash..HEAD") -Silent

    $result = [ordered]@{
        repo = $root; since = $since; sinceCommit = $sinceHash; until = 'HEAD'
        commits = $commits; filesChanged = @($statR.Output | Where-Object { $_.Trim() })
    }
    if (-not $Stat) {
        $diffR = Invoke-Native -FilePath 'git' -ArgumentList @('-C', $root, 'diff', "$sinceHash..HEAD") -Silent
        $result.diff = $diffR.Output -join "`n"
    }
    $result
}
