# Comando Git.

$gitRepoParam = { New-DevToolParam Repo -Help 'Ruta local de un repo git (default: directorio actual); en "File" tambien owner/repo o URL de GitHub' }

Register-DevToolCommand 'Git' 'Repositorios git: bajar un archivo, ver un commit o los cambios desde un PR/commit/rama (data = resultado)' -Group 'Utilidades' -Actions @(
    New-DevToolAction 'File' 'Descarga un archivo de un repo (local, o GitHub sin clonar) en un ref dado' -Effect write -Params @(
        New-DevToolParam FilePath -Required -Help 'Ruta del archivo dentro del repositorio'
        New-DevToolParam OutFile -Required -Help 'Donde guardarlo'
        (& $gitRepoParam)
        New-DevToolParam Ref -Default 'HEAD' -Help 'Rama, tag o commit'
    ) -Run { param($p, $ctx) Invoke-GitGetFile -FilePath $p.FilePath -OutFile $p.OutFile -Repo $p.Repo -Ref $p.Ref }

    New-DevToolAction 'Commit' 'Metadatos y diff de un commit de un repo local' -Params @(
        New-DevToolParam Commit -Required -Help 'Sha, rama o tag'
        (& $gitRepoParam)
        New-DevToolParam Stat -Type switch -Help 'Solo la lista de archivos cambiados, sin el diff completo'
        New-DevToolParam File -Help 'Limita el diff a un archivo del repo'
    ) -Run { param($p, $ctx) Invoke-GitShowCommit -Commit $p.Commit -Repo $p.Repo -Stat:$p.Stat -File $p.File }

    New-DevToolAction 'ChangesSince' 'Commits y diff desde un PR (ultimo merge), commit, rama o tag hasta HEAD' -Params @(
        New-DevToolParam Since -Help 'Commit, rama o tag de partida; sin indicarlo usa el ultimo merge (PR) en -Base'
        New-DevToolParam Base -Help 'Rama base para detectar el ultimo merge cuando no se indica -Since (default: main o master)'
        (& $gitRepoParam)
        New-DevToolParam Stat -Type switch -Help 'Solo la lista de archivos cambiados, sin el diff completo'
    ) -Run { param($p, $ctx) Invoke-GitChangesSince -Since $p.Since -Repo $p.Repo -Base $p.Base -Stat:$p.Stat }
)
