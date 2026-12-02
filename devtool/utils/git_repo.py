"""Comando Git: bajar un archivo de un repo, ver un commit o los cambios desde un PR/commit/rama.

Equivalente a lib/utils/GitRepo.ps1. Repos locales via `git`; repos de GitHub no clonados
(owner/repo o URL) via `gh api`, solo para `File`.
"""

import os
import re
from pathlib import Path
from typing import Optional

from devtool.core import runtime, ui
from devtool.core.errors import UsageError
from devtool.core.process_run import run_native

_GITHUB_SLUG_RE = re.compile(r"^(?:https?://github\.com/)?([\w.-]+/[\w.-]+?)(?:\.git)?/?$")


def resolve_git_repo(repo: Optional[str]) -> Optional[str]:
    path = repo if repo else os.getcwd()
    if not os.path.isdir(path):
        return None
    r = run_native("git", ["-C", path, "rev-parse", "--show-toplevel"], silent=True, allow_failure=True)
    if r.exit_code != 0:
        raise Exception("No es un repositorio git: {}".format(path))
    return r.output[-1].strip() if r.output else path


def get_github_slug(repo: str) -> Optional[str]:
    m = _GITHUB_SLUG_RE.match(repo or "")
    return m.group(1) if m else None


def invoke_git_get_file(file_path: Optional[str], out_file: Optional[str], repo: Optional[str], ref: Optional[str]) -> dict:
    if not file_path:
        raise UsageError("Falta -FilePath <ruta dentro del repositorio>.")
    if not out_file:
        raise UsageError("Falta -OutFile <destino>.")
    ref = ref or "HEAD"

    looks_local = (not repo) or os.path.isdir(repo)
    if looks_local:
        root = resolve_git_repo(repo)
        git_path = file_path.replace("\\", "/")
        ui.write_log("Leyendo {}@{} en {}".format(git_path, ref, root), "Step")
        r = run_native("git", ["-C", root, "show", "{}:{}".format(ref, git_path)], allow_failure=True)
        if r.exit_code != 0:
            raise Exception("No se encontro '{}' en '{}' ({}). {}".format(file_path, ref, root, " | ".join(r.output[-5:])))
        content = "\n".join(r.output)
        if runtime.dry_run:
            ui.write_log("[DRY-RUN] Se guardaria en {} ({} caracteres)".format(out_file, len(content)), "Ok")
            return {"source": root, "ref": ref, "path": file_path, "outFile": out_file, "dryRun": True}
        Path(out_file).write_text(content, encoding="utf-8", newline="\n")
        ui.write_log("Guardado en {}".format(out_file), "Ok")
        return {"source": root, "ref": ref, "path": file_path, "outFile": out_file, "bytes": os.path.getsize(out_file)}

    slug = get_github_slug(repo)
    if not slug:
        raise UsageError("No se entiende -Repo '{}': usa una ruta local a un repo git, o 'owner/repo' / una URL de GitHub.".format(repo))
    api_path = "repos/{}/contents/{}".format(slug, file_path.replace("\\", "/"))
    ui.write_log("Descargando {}@{} de GitHub {} (gh api)".format(file_path, ref, slug), "Step")
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se descargaria {} (ref={}) -> {}".format(api_path, ref, out_file), "Ok")
        return {"source": slug, "ref": ref, "path": file_path, "outFile": out_file, "dryRun": True}
    r = run_native("gh", ["api", api_path, "-H", "Accept: application/vnd.github.raw", "-F", "ref={}".format(ref)])
    if r.exit_code != 0:
        raise Exception("No se pudo descargar '{}' de '{}' ({}). {}".format(file_path, slug, ref, " | ".join(r.output[-5:])))
    Path(out_file).write_text("\n".join(r.output), encoding="utf-8", newline="\n")
    ui.write_log("Guardado en {}".format(out_file), "Ok")
    return {"source": slug, "ref": ref, "path": file_path, "outFile": out_file, "bytes": os.path.getsize(out_file)}


def invoke_git_show_commit(commit: Optional[str], repo: Optional[str], stat: bool = False, file: Optional[str] = None) -> dict:
    if not commit:
        raise UsageError("Falta -Commit <sha|rama|tag>.")
    root = resolve_git_repo(repo)
    if not root:
        raise UsageError("No se encontro un repositorio git en {}.".format(repo or os.getcwd()))
    ui.write_log("Commit {} en {}".format(commit, root), "Step")

    meta = run_native("git", ["-C", root, "show", "-s", "--format=%H%n%an <%ae>%n%aI%n%s%n%b", commit], allow_failure=True)
    if meta.exit_code != 0:
        raise Exception("No existe el commit '{}' en {}.".format(commit, root))
    lines = meta.output
    git_hash, author, date, subject = lines[0], lines[1], lines[2], lines[3]
    body = "\n".join(lines[4:]).strip()

    files_out = run_native("git", ["-C", root, "show", "--stat", "--format=", commit], silent=True)
    files_changed = [line for line in files_out.output if line.strip() and not re.match(r"^\s*\d+ files? changed", line)]

    diff = None
    if not stat:
        diff_args = ["-C", root, "show", "--format=", commit]
        if file:
            diff_args += ["--", file]
        diff_out = run_native("git", diff_args, silent=True)
        diff = "\n".join(diff_out.output)

    return {"commit": git_hash, "author": author, "date": date, "subject": subject, "body": body, "filesChanged": files_changed, "diff": diff}


def get_git_default_branch(root: str) -> str:
    for b in ("main", "master"):
        r = run_native("git", ["-C", root, "rev-parse", "--verify", b], silent=True, allow_failure=True)
        if r.exit_code == 0:
            return b
    r = run_native("git", ["-C", root, "rev-parse", "--abbrev-ref", "HEAD"], silent=True)
    return r.output[-1].strip() if r.output else "HEAD"


def invoke_git_changes_since(since: Optional[str], repo: Optional[str], base: Optional[str], stat: bool = False) -> dict:
    root = resolve_git_repo(repo)
    if not root:
        raise UsageError("No se encontro un repositorio git en {}.".format(repo or os.getcwd()))
    base = base or get_git_default_branch(root)

    if not since:
        ui.write_log("Buscando el ultimo merge (PR) en {}".format(base), "Step")
        r = run_native("git", ["-C", root, "log", "--merges", "--first-parent", "-n", "1", "--format=%H", base], allow_failure=True)
        if r.exit_code != 0 or not [line for line in r.output if line.strip()]:
            raise Exception("No se encontro ningun merge (PR) en '{}'; indica -Since <commit|rama|tag>.".format(base))
        since = r.output[-1].strip()
    verify = run_native("git", ["-C", root, "rev-parse", "--verify", since], silent=True, allow_failure=True)
    if verify.exit_code != 0:
        raise Exception("No existe la referencia '{}' en {}.".format(since, root))
    since_hash = verify.output[-1].strip()
    ui.write_log("Cambios desde {} ({}) hasta HEAD".format(since, since_hash), "Step")

    log_r = run_native("git", ["-C", root, "log", "--format=%H|%an|%aI|%s", "{}..HEAD".format(since_hash)], silent=True)
    commits = []
    for line in log_r.output:
        if not line.strip():
            continue
        parts = line.split("|", 3)
        commits.append({"commit": parts[0], "author": parts[1], "date": parts[2], "subject": parts[3] if len(parts) > 3 else ""})
    stat_r = run_native("git", ["-C", root, "diff", "--stat", "{}..HEAD".format(since_hash)], silent=True)

    result = {
        "repo": root, "since": since, "sinceCommit": since_hash, "until": "HEAD",
        "commits": commits, "filesChanged": [line for line in stat_r.output if line.strip()],
    }
    if not stat:
        diff_r = run_native("git", ["-C", root, "diff", "{}..HEAD".format(since_hash)], silent=True)
        result["diff"] = "\n".join(diff_r.output)
    return result
