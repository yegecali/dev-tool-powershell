"""Configuracion de GitHub Copilot en otro proyecto para que use dev-tool. Equivalente a
lib/diagnostics/CopilotSetup.ps1."""

import hashlib
import json
import os
import shutil
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional

from devtool.core import runtime, ui
from devtool.core.errors import UsageError
from devtool.core.registry import DEVTOOL_VERSION

_ROOT = Path(__file__).resolve().parent.parent.parent
_KINDS = ["instructions", "agents", "prompts", "skills"]
_MANIFEST_NAME = "dev-tool-copilot.json"


def _template_dir() -> Path:
    return _ROOT / "copilot" / "templates"


def _devtool_command_text() -> str:
    """Como se invoca dev-tool desde la terminal del IDE. A diferencia del PS1 (dev-tool.cmd, siempre
    funciona pese a politicas de ejecucion), en Python usamos el entry point `dev-tool` si esta
    instalado (pip install -e .), o si no, `python <ruta>\\dev-tool.py`."""
    if shutil.which("dev-tool"):
        return "dev-tool"
    py = shutil.which("python") or "python"
    script = str(_ROOT / "dev-tool.py")
    return '{} "{}"'.format(py, script) if " " in script else "{} {}".format(py, script)


def _text_hash(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _copilot_files(only: Optional[List[str]], devtool_cmd: str) -> List[Dict[str, str]]:
    base = _template_dir()
    if not base.is_dir():
        raise Exception("No existen las plantillas de Copilot en {}.".format(base))
    out = []
    for f in sorted(base.rglob("*")):
        if not f.is_file():
            continue
        rel = str(f.relative_to(base))
        kind = rel.split(os.sep)[0]
        if only and kind not in only:
            continue
        content = f.read_text(encoding="utf-8").replace("{{DEVTOOL}}", devtool_cmd)
        out.append({"kind": kind, "rel": rel, "content": content})
    return out


def _resolve_project(path: Optional[str]) -> str:
    target = path or os.getcwd()
    if not os.path.isdir(target):
        raise UsageError("No existe la carpeta del proyecto: {}".format(target))
    full = str(Path(target).resolve()).rstrip("\\")
    if full.lower() == str(_ROOT).rstrip("\\").lower():
        ui.write_log("Instalando en el propio repositorio de dev-tool.", "Warn")
    return full


def _read_manifest(github_dir: str) -> Dict[str, str]:
    file_path = os.path.join(github_dir, _MANIFEST_NAME)
    out: Dict[str, str] = {}
    if os.path.isfile(file_path):
        data = json.loads(Path(file_path).read_text(encoding="utf-8"))
        for e in data.get("files", []) or []:
            if e:
                out[str(e.get("path"))] = str(e.get("sha256"))
    return out


def _save_manifest(github_dir: str, files: Dict[str, str], devtool_cmd: str) -> None:
    file_path = os.path.join(github_dir, _MANIFEST_NAME)
    if not files:
        try:
            os.remove(file_path)
        except OSError:
            pass
        return
    data = {
        "generator": "dev-tool {}".format(DEVTOOL_VERSION),
        "devtool": devtool_cmd,
        "installedAt": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "note": 'Archivos instalados por "dev-tool Copilot Install". Para quitarlos: dev-tool Copilot Uninstall.',
        "files": [{"path": k, "sha256": files[k]} for k in sorted(files)],
    }
    Path(file_path).write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")


def install_copilot_config(path: Optional[str], only: Optional[List[str]], force: bool = False) -> Dict[str, Any]:
    project = _resolve_project(path)
    github = os.path.join(project, ".github")
    devtool_cmd = _devtool_command_text()
    ui.write_log("Configurando Copilot en {}".format(github), "Step")
    ui.write_log("dev-tool se invocara como: {}".format(devtool_cmd))
    manifest = _read_manifest(github)
    rows = []
    for f in _copilot_files(only, devtool_cmd):
        dest = os.path.join(github, f["rel"])
        new_hash = _text_hash(f["content"])
        if not os.path.exists(dest):
            status = "creado"
        else:
            current = _text_hash(Path(dest).read_text(encoding="utf-8"))
            if current == new_hash:
                status = "sin cambios"
            elif force:
                status = "reemplazado"
            elif manifest.get(f["rel"]) == current:
                status = "actualizado"
            elif f["rel"] in manifest:
                status = "modificado por ti (usa -Force)"
            else:
                status = "ya existia (usa -Force)"

        if status in ("creado", "reemplazado", "actualizado"):
            if runtime.dry_run:
                status = "[DRY-RUN] {}".format(status)
            else:
                os.makedirs(os.path.dirname(dest), exist_ok=True)
                Path(dest).write_text(f["content"], encoding="utf-8")
                manifest[f["rel"]] = new_hash
        elif status == "sin cambios":
            manifest[f["rel"]] = new_hash
        rows.append({"kind": f["kind"], "file": ".github\\{}".format(f["rel"]), "status": status})

    if not runtime.dry_run:
        _save_manifest(github, manifest, devtool_cmd)
    for r in rows:
        ui.write_log("{:<13} {:<45} {}".format(r["kind"], r["file"], r["status"]))
    skipped = sum(1 for r in rows if "usa -Force" in r["status"])
    if skipped:
        ui.write_log("{} archivo(s) no se tocaron porque ya existian con otro contenido (usa -Force para reemplazarlos).".format(skipped), "Warn")
    ui.write_log('Abre el proyecto en VS Code o IntelliJ: chat de Copilot en modo Agent, agentes "dev-tool" y "atlassian", prompts con /.', "Ok")
    return {"project": project, "devtool": devtool_cmd, "files": rows}


def get_copilot_config_status(path: Optional[str]) -> Dict[str, Any]:
    project = _resolve_project(path)
    github = os.path.join(project, ".github")
    manifest = _read_manifest(github)
    devtool_cmd = _devtool_command_text()
    ui.write_log("Copilot en {}".format(github), "Step")
    rows = []
    for f in _copilot_files(None, devtool_cmd):
        dest = os.path.join(github, f["rel"])
        if not os.path.exists(dest):
            status = "no instalado"
        else:
            current = _text_hash(Path(dest).read_text(encoding="utf-8"))
            if current == _text_hash(f["content"]):
                status = "al dia"
            elif f["rel"] not in manifest:
                status = "existe un archivo propio del proyecto"
            elif manifest[f["rel"]] == current:
                status = "hay version nueva (Install)"
            else:
                status = "modificado por ti"
        rows.append({"kind": f["kind"], "file": ".github\\{}".format(f["rel"]), "status": status})
    for r in rows:
        ui.write_log("{:<13} {:<45} {}".format(r["kind"], r["file"], r["status"]))
    return {"project": project, "installed": bool(manifest), "devtool": devtool_cmd, "files": rows}


def uninstall_copilot_config(path: Optional[str], force: bool = False) -> List[Dict[str, str]]:
    project = _resolve_project(path)
    github = os.path.join(project, ".github")
    manifest = _read_manifest(github)
    ui.write_log("Quitando la configuracion de Copilot de dev-tool en {}".format(github), "Step")
    if not manifest:
        ui.write_log("No hay nada instalado por dev-tool en este proyecto.", "Warn")
        return []
    rows = []
    for rel in sorted(manifest):
        dest = os.path.join(github, rel)
        if not os.path.exists(dest):
            status = "ya no existia"
        elif not force and _text_hash(Path(dest).read_text(encoding="utf-8")) != manifest[rel]:
            status = "modificado por ti: se conserva (usa -Force)"
        elif runtime.dry_run:
            status = "[DRY-RUN] eliminado"
        else:
            os.remove(dest)
            status = "eliminado"
        if status in ("eliminado", "ya no existia"):
            manifest.pop(rel, None)
        rows.append({"file": ".github\\{}".format(rel), "status": status})

    if not runtime.dry_run:
        for kind in _KINDS:
            d = os.path.join(github, kind)
            if not os.path.isdir(d):
                continue
            for dirpath, dirnames, filenames in sorted(os.walk(d), key=lambda t: -len(t[0])):
                if not os.listdir(dirpath):
                    try:
                        os.rmdir(dirpath)
                    except OSError:
                        pass
        _save_manifest(github, manifest, _devtool_command_text())
    for r in rows:
        ui.write_log("{:<45} {}".format(r["file"], r["status"]))
    return rows
