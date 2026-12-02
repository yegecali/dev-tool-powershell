"""Comandos propios de dev-tool: Install/Uninstall, Logs, Copilot, Dev Test/Lint.
Equivalente a lib/core/System.ps1 (Install/Uninstall) + lib/diagnostics/DevTasks.ps1 (Logs, Dev) +
lib/diagnostics/CopilotSetup.ps1 (Copilot)."""

import ast
import importlib.util
import os
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

from devtool.diagnostics import copilot_setup
from devtool.core import log as devlog, runtime, ui
from devtool.core.errors import ErrorWithData
from devtool.java.env import add_path_entries, format_path_entry, get_env_registry_value, send_environment_change, set_env_registry_value
from devtool.core.registry import Action, Command, Param, register_command

_ROOT = Path(__file__).resolve().parent.parent.parent


def _install_devtool(remove: bool = False) -> Dict[str, Any]:
    dir_ = str(_ROOT)
    raw = get_env_registry_value("Path", "User")
    entries = [e for e in (raw.split(";") if raw else []) if e.strip()]
    present = any(format_path_entry(e) == format_path_entry(dir_) for e in entries)

    if remove:
        if not present:
            ui.write_log("{} no esta en el PATH del usuario.".format(dir_), "Warn")
            return {"path": dir_, "inPath": False}
        kept = [e for e in entries if format_path_entry(e) != format_path_entry(dir_)]
        set_env_registry_value("Path", ";".join(kept), "User", kind="ExpandString")
        if not runtime.dry_run:
            send_environment_change()
        ui.write_log("{} del PATH: {}".format("Se quitaria" if runtime.dry_run else "Quitado", dir_), "Ok")
        return {"path": dir_, "inPath": bool(runtime.dry_run)}

    if present:
        ui.write_log("dev-tool ya esta en el PATH ({}).".format(dir_), "Ok")
    else:
        add_path_entries([dir_], "User")
        ui.write_log("{} al PATH del usuario: {}".format("Se agregaria" if runtime.dry_run else "Agregado", dir_), "Ok")
    # El PATH solo tiene dev-tool.py (no hay .cmd/.exe propio, a proposito: ver MIGRATION_PYTHON.md), asi
    # que "escribe: dev-tool" seria falso salvo que ademas este instalado como paquete (pip install -e .).
    ui.write_log("Abre una terminal nueva y escribe: python dev-tool.py", "Ok")
    ui.write_log('O instala el paquete ("pip install -e .") para usar directamente: dev-tool', "Step")
    return {"path": dir_, "inPath": True}


def _run_install(p, ctx):
    return _install_devtool(remove=False)


def _run_uninstall(p, ctx):
    return _install_devtool(remove=True)


def _run_logs(p, ctx):
    lines = p.get("Lines") or 60
    if not devlog.log_file or not os.path.isfile(devlog.log_file):
        ui.write_log("Todavia no hay log de hoy.", "Warn")
        return []
    ui.write_log("Log: {}".format(devlog.log_file), "Step")
    content = Path(devlog.log_file).read_text(encoding="utf-8", errors="replace").splitlines()
    tail = content[-lines:] if lines else content
    for line in tail:
        print(line)
    return tail


def _invoke_dev_tests(filter_: Optional[str] = None, out_file: Optional[str] = None, detailed: bool = False) -> Dict[str, Any]:
    tests_dir = _ROOT / "tests_py"
    if not tests_dir.is_dir():
        raise Exception("No existe {}".format(tests_dir))
    args = [sys.executable, "-m", "pytest", str(tests_dir)]
    if filter_:
        args += ["-k", filter_]
    if detailed:
        args.append("-v")
    if out_file:
        args += ["--junitxml", out_file]
    ui.write_log("Ejecutando tests (pytest)", "Step")
    start = time.monotonic()
    proc = subprocess.run(args, capture_output=True, text=True, cwd=str(_ROOT))
    duration = time.monotonic() - start
    output = (proc.stdout or "") + (proc.stderr or "")
    for line in output.splitlines():
        if line.strip():
            print(line)

    import re

    total = passed = failed = 0
    m = re.search(r"(\d+) passed", output)
    if m:
        passed = int(m.group(1))
    m = re.search(r"(\d+) failed", output)
    if m:
        failed = int(m.group(1))
    m = re.search(r"(\d+) error", output)
    errors = int(m.group(1)) if m else 0
    total = passed + failed + errors
    failures: List[str] = [line.strip() for line in output.splitlines() if line.startswith("FAILED ")]

    summary = {"total": total, "passed": passed, "failed": failed + errors, "failures": failures, "durationSeconds": round(duration, 1)}
    if summary["failed"] > 0 or proc.returncode not in (0, 1):
        # pytest exit 1 = hubo fallos (ya reflejado en 'failed'); otros codigos son error real del runner
        if proc.returncode not in (0, 1):
            raise ErrorWithData("pytest termino con codigo {} (revisa la salida).".format(proc.returncode), summary)
        raise ErrorWithData("{} test(s) fallaron de {}.".format(summary["failed"], summary["total"]), summary)
    ui.write_log("{} de {} tests OK ({}s).".format(summary["passed"], summary["total"], summary["durationSeconds"]), "Ok")
    return summary


def _run_dev_test(p, ctx):
    return _invoke_dev_tests(p.get("Filter"), p.get("OutFile"), bool(p.get("Detailed")))


def _invoke_dev_lint(path: Optional[str] = None) -> Dict[str, Any]:
    """Sin PSScriptAnalyzer (eso era para los .ps1): para devtool/ (Python) se usa pyflakes si esta
    instalado (pip, opcional, nunca requerido para que dev-tool funcione) y si no, un chequeo de
    sintaxis con ast.parse/py_compile (siempre disponible, stdlib). Documentado en MIGRATION_PYTHON.md:
    decision de no tener un linter de terceros como dependencia obligatoria."""
    target = Path(path) if path else (_ROOT / "devtool")
    if not target.exists():
        raise Exception("No existe {}".format(target))
    files = sorted(target.rglob("*.py")) if target.is_dir() else [target]
    files = [f for f in files if "__pycache__" not in f.parts]
    ui.write_log("Analizando {} ({} archivo(s))".format(target, len(files)), "Step")

    has_pyflakes = importlib.util.find_spec("pyflakes") is not None
    issues: List[Dict[str, Any]] = []
    if has_pyflakes:
        from pyflakes.api import checkPath
        from pyflakes.reporter import Reporter
        import io

        for f in files:
            out, err = io.StringIO(), io.StringIO()
            checkPath(str(f), Reporter(out, err))
            for line in out.getvalue().splitlines() + err.getvalue().splitlines():
                if not line.strip():
                    continue
                issues.append({"file": str(f.relative_to(_ROOT)), "line": None, "severity": "Warning", "rule": "pyflakes", "message": line})
    else:
        ui.write_log("pyflakes no esta instalado: solo se valida sintaxis (ast.parse). pip install pyflakes para mas reglas.", "Info")
        for f in files:
            try:
                ast.parse(f.read_text(encoding="utf-8"), filename=str(f))
            except SyntaxError as exc:
                issues.append({"file": str(f.relative_to(_ROOT)), "line": exc.lineno, "severity": "Error", "rule": "SyntaxError", "message": str(exc)})

    for i in issues:
        print("  {:<40} {:<8} {:<10} {}".format(i["file"], i["line"] or "", i["severity"], i["message"]))
    errors = sum(1 for i in issues if i["severity"] == "Error")
    warnings = sum(1 for i in issues if i["severity"] == "Warning")
    result = {"files": len(files), "errors": errors, "warnings": warnings, "issues": issues}
    if errors or warnings:
        raise ErrorWithData("Lint: {} error(es), {} aviso(s) en {} archivo(s).".format(errors, warnings, len(files)), result)
    ui.write_log("Sin hallazgos en {} archivo(s).".format(len(files)), "Ok")
    return result


def _run_dev_lint(p, ctx):
    return _invoke_dev_lint(p.get("Path"))


_copilot_path = lambda: Param("Path", help="Carpeta del proyecto (default: la carpeta actual)")  # noqa: E731


register_command(
    Command(name="Install", help="Agrega dev-tool al PATH del usuario", group="dev-tool", actions=[
        Action(name="", help="Agrega la carpeta de dev-tool al PATH (sin administrador)", effect="write", run=_run_install),
    ])
)

register_command(
    Command(name="Uninstall", help="Quita dev-tool del PATH del usuario", group="dev-tool", actions=[
        Action(name="", help="Quita la carpeta de dev-tool del PATH", effect="write", run=_run_uninstall),
    ])
)

register_command(
    Command(name="Logs", help="Log de hoy (%LOCALAPPDATA%\\dev-tool\\logs)", group="dev-tool", actions=[
        Action(name="", help="Ultimas lineas del log", params=[Param("Lines", type="int", default=60, help="Cantidad de lineas")], run=_run_logs),
    ])
)

register_command(
    Command(name="Dev", help="Desarrollo de dev-tool: tests (pytest) y analisis estatico", group="dev-tool", actions=[
        Action(
            name="Test", help="Ejecuta los tests de tests_py/ con pytest",
            params=[
                Param("Filter", help="Solo los tests cuyo nombre contiene este texto"),
                Param("OutFile", help="Reporte JUnit XML (para CI)"),
                Param("Detailed", type="switch", help="Mostrar cada test"),
            ],
            run=_run_dev_test,
        ),
        Action(
            name="Lint", help="Analiza devtool/ (pyflakes si esta instalado; si no, solo sintaxis)",
            params=[Param("Path", help="Archivo o carpeta (default: devtool/)")],
            run=_run_dev_lint,
        ),
    ])
)

register_command(
    Command(name="Copilot", help="Configura GitHub Copilot (VS Code / IntelliJ) en un proyecto para que use dev-tool", group="dev-tool", actions=[
        Action(
            name="Install", help="Copia instrucciones, agentes, prompts y skills a <proyecto>\\.github (no copia los scripts)",
            effect="write",
            params=[
                _copilot_path(),
                Param("Only", type="string[]", values=["instructions", "agents", "prompts", "skills"], help="Solo estos tipos (separados por coma)"),
                Param("Force", type="switch", help="Reemplazar archivos que ya existian o que modificaste"),
            ],
            run=lambda p, ctx: copilot_setup.install_copilot_config(p.get("Path"), p.get("Only"), bool(p.get("Force"))),
        ),
        Action(
            name="Status", help="Que esta instalado en un proyecto y si hay version nueva",
            params=[_copilot_path()],
            run=lambda p, ctx: copilot_setup.get_copilot_config_status(p.get("Path")),
        ),
        Action(
            name="Uninstall", help="Quita los archivos que instalo dev-tool (conserva los que modificaste salvo -Force)",
            effect="write",
            params=[_copilot_path(), Param("Force", type="switch", help="Borrar tambien los que modificaste")],
            run=lambda p, ctx: copilot_setup.uninstall_copilot_config(p.get("Path"), bool(p.get("Force"))),
        ),
    ])
)
