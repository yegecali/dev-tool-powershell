"""Comando Config: validacion de config\\*.json contra config\\schemas\\. Equivalente a
lib/diagnostics/ConfigValidate.ps1 (que a su vez usa lib/diagnostics/ConfigSchema.ps1 ->
devtool/diagnostics/config_schema.py)."""

import os
from pathlib import Path
from typing import Any, Dict, List, Optional

from devtool.diagnostics import config_schema
from devtool.core import ui
from devtool.core.config import read_json_file
from devtool.core.errors import ErrorWithData, UsageError
from devtool.core.registry import Action, Command, Param, register_command

_SCHEMA_DIR = Path(__file__).resolve().parent.parent.parent / "config" / "schemas"

# Nombre -> (clave en ctx, archivo de esquema). Mismo mapeo que Get-ConfigFileMap en PS1.
_NAME_MAP = {
    "settings": ("configPath", "settings.schema.json"),
    "domains": ("domainsPath", "domains.schema.json"),
    "profiles": ("profilesConfigPath", "profiles.schema.json"),
    "redis": ("redisConfigPath", "redis.schema.json"),
    "kafka": ("kafkaConfigPath", "kafka.schema.json"),
    "h2": ("h2ConfigPath", "h2.schema.json"),
    "jars": ("jarsConfigPath", "jars.schema.json"),
    "jira": ("jiraConfigPath", "atlassian.schema.json"),
    "confluence": ("confluenceConfigPath", "atlassian.schema.json"),
}


def _config_file_map(ctx: Dict[str, Any]) -> Dict[str, Dict[str, str]]:
    return {
        name: {"file": ctx.get(ctx_key), "schema": str(_SCHEMA_DIR / schema_file)}
        for name, (ctx_key, schema_file) in _NAME_MAP.items()
    }


def _test_config_file(name: str, file_path: Optional[str], schema_path: str) -> Dict[str, Any]:
    if not file_path or not os.path.exists(file_path):
        return {"name": name, "file": file_path, "status": "missing", "issues": []}

    try:
        value = read_json_file(file_path)
    except Exception as exc:  # noqa: BLE001 - igual que el catch generico del PS1
        return {
            "name": name, "file": file_path, "status": "error",
            "issues": [{"path": "$", "level": "error", "message": "JSON invalido: {}".format(exc)}],
        }

    issues: List[Dict[str, str]] = []
    if os.path.exists(schema_path):
        schema_obj = read_json_file(schema_path)
        config_schema.test_json_against_schema(value, schema_obj, "$", issues)

    if any(i["level"] == "error" for i in issues):
        status = "error"
    elif issues:
        status = "warning"
    else:
        status = "ok"
    return {"name": name, "file": file_path, "status": status, "issues": issues}


def _run_validate(p, ctx):
    file_map = _config_file_map(ctx)
    name = p.get("Name")
    if name:
        if name not in file_map:
            raise UsageError("Archivo de config desconocido: '{}'. Usa: {}.".format(name, ", ".join(file_map.keys())))
        names = [name]
    else:
        names = list(file_map.keys())

    ui.write_log("Validando archivos de configuracion", "Step")
    results = []
    for n in names:
        r = _test_config_file(n, file_map[n]["file"], file_map[n]["schema"])
        if r["status"] == "ok":
            ui.write_log("{:<11} OK         {}".format(n, r["file"]), "Ok")
        elif r["status"] == "missing":
            ui.write_log("{:<11} no existe  {}".format(n, r["file"]), "Info")
        elif r["status"] == "warning":
            ui.write_log("{:<11} avisos     {}".format(n, r["file"]), "Warn")
        else:
            ui.write_log("{:<11} ERRORES    {}".format(n, r["file"]), "Error")
        for issue in r["issues"]:
            mark = "x" if issue["level"] == "error" else "!"
            print("      {} {}: {}".format(mark, issue["path"], issue["message"]))
        results.append(r)

    errors = [r for r in results if r["status"] == "error"]
    if errors:
        # Igual que el PS1 (ConfigValidate.ps1: $script:ResultData = $results; throw ...): fallo de
        # ejecucion (exit 1, no de uso) con `data` ya lleno con los resultados completos.
        raise ErrorWithData("Configuracion invalida en: {}.".format(", ".join(r["name"] for r in errors)), results)
    return results


def _run_paths(p, ctx):
    file_map = _config_file_map(ctx)
    rows = []
    for name, info in file_map.items():
        exists = bool(info["file"] and os.path.exists(info["file"]))
        rows.append({"name": name, "file": info["file"], "exists": exists})
        ui.write_log("{:<11} {}{}".format(name, info["file"], "" if exists else "  (no existe)"))
    return rows


register_command(
    Command(
        name="Config",
        help="Archivos de configuracion: validacion contra los esquemas JSON",
        group="Diagnostico",
        actions=[
            Action(
                name="Validate", help="Valida config\\*.json (sintaxis, tipos, claves obligatorias y desconocidas)",
                params=[Param("Name", values=list(_NAME_MAP.keys()), help="Validar solo un archivo")],
                run=_run_validate,
            ),
            Action(name="Paths", help="Rutas de los archivos de configuracion en uso", run=_run_paths),
        ],
    )
)
