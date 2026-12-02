"""Comando Git. Equivalente a lib/utils/GitCommands.ps1."""

from devtool.utils.git_repo import invoke_git_changes_since, invoke_git_get_file, invoke_git_show_commit
from devtool.core.registry import Action, Command, Param, register_command


def _repo_param() -> Param:
    return Param("Repo", help='Ruta local de un repo git (default: directorio actual); en "File" tambien owner/repo o URL de GitHub')


register_command(
    Command(
        name="Git",
        help="Repositorios git: bajar un archivo, ver un commit o los cambios desde un PR/commit/rama (data = resultado)",
        group="Utilidades",
        actions=[
            Action(
                name="File", help="Descarga un archivo de un repo (local, o GitHub sin clonar) en un ref dado", effect="write",
                params=[
                    Param("FilePath", required=True, help="Ruta del archivo dentro del repositorio"),
                    Param("OutFile", required=True, help="Donde guardarlo"),
                    _repo_param(),
                    Param("Ref", default="HEAD", help="Rama, tag o commit"),
                ],
                run=lambda p, ctx: invoke_git_get_file(p.get("FilePath"), p.get("OutFile"), p.get("Repo"), p.get("Ref")),
            ),
            Action(
                name="Commit", help="Metadatos y diff de un commit de un repo local",
                params=[
                    Param("Commit", required=True, help="Sha, rama o tag"),
                    _repo_param(),
                    Param("Stat", type="switch", help="Solo la lista de archivos cambiados, sin el diff completo"),
                    Param("File", help="Limita el diff a un archivo del repo"),
                ],
                run=lambda p, ctx: invoke_git_show_commit(p.get("Commit"), p.get("Repo"), bool(p.get("Stat")), p.get("File")),
            ),
            Action(
                name="ChangesSince", help="Commits y diff desde un PR (ultimo merge), commit, rama o tag hasta HEAD",
                params=[
                    Param("Since", help="Commit, rama o tag de partida; sin indicarlo usa el ultimo merge (PR) en -Base"),
                    Param("Base", help="Rama base para detectar el ultimo merge cuando no se indica -Since (default: main o master)"),
                    _repo_param(),
                    Param("Stat", type="switch", help="Solo la lista de archivos cambiados, sin el diff completo"),
                ],
                run=lambda p, ctx: invoke_git_changes_since(p.get("Since"), p.get("Repo"), p.get("Base"), bool(p.get("Stat"))),
            ),
        ],
    )
)
