"""Eleccion de la version de Java/Maven a usar (pide, usa la default, o modo no interactivo).

Equivalente a lib/java/VersionSelect.ps1 (la parte de eleccion; la deteccion vive en
devtool/java/versions.py).
"""

import os
from typing import Any, Dict, List, Optional

from devtool.core import runtime, ui
from devtool.core.errors import UsageError
from devtool.java.versions import TOOL_INFO, find_tool_version, format_tool_entry, get_tool_versions, new_tool_entry


def get_tool_version_from_path(tool: str, requested: str):
    if not any(c in requested for c in ("\\", "/", ":")):
        return None
    info = TOOL_INFO[tool]
    path = os.path.expandvars(requested.strip().strip('"'))
    if not os.path.isdir(path):
        raise Exception("No existe la carpeta {}.".format(path))
    home_path = os.path.abspath(path).rstrip("\\")
    if not os.path.isfile(os.path.join(home_path, info["exe"])) and os.path.basename(home_path).lower() == "bin":
        home_path = os.path.dirname(home_path)
    if not os.path.isfile(os.path.join(home_path, info["exe"])):
        raise Exception("{} no es una instalacion de {}: no tiene {}.".format(home_path, info["label"], info["exe"]))
    section = "java" if tool == "java" else "maven"
    ui.write_log(
        "{} en {} no esta en settings.json: se usa igual. Para tenerla siempre a mano, agregala a {}.versions.".format(
            info["label"], home_path, section
        ),
        "Warn",
    )
    return new_tool_entry(tool, home_path)


def select_tool_version(
    config: Dict[str, Any], config_dir: str, tool: str, requested: Optional[str] = None,
    no_prompt: bool = False, prefer_active: bool = False, allow_all: bool = False,
):
    label = TOOL_INFO[tool]["label"]
    versions = get_tool_versions(config, config_dir, tool)
    valid = [v for v in versions if v.valid]

    if requested:
        if allow_all and requested.strip().lower() in ("all", "todas"):
            return valid
        found = find_tool_version(versions, requested) if versions else None
        if not found:
            found = get_tool_version_from_path(tool, requested)
        if not found:
            names = ", ".join(v.name for v in versions) if versions else "ninguna"
            raise Exception(
                "No hay {} '{}' en settings.json (disponibles: {}). Tambien puedes pasar la carpeta de la instalacion.".format(
                    label, requested, names
                )
            )
        if not found.valid:
            raise Exception("{} '{}' no existe en {}".format(label, found.name, found.home))
        return found

    if not versions:
        return None
    if not valid:
        raise Exception("Ninguna version de {} configurada en settings.json existe en disco.".format(label))

    default = next((v for v in versions if v.is_default and v.valid), None) or valid[0]
    if prefer_active:
        active = next((v for v in valid if v.is_active), None)
        if active:
            default = active

    if len(valid) == 1 or no_prompt:
        return default
    if runtime.non_interactive:
        flag = "-JavaVersion" if tool == "java" else "-MavenVersion"
        ui.write_log(
            "Modo no interactivo: se usa {} {} ({}). Para otra version usa {}.".format(label, default.name, default.home, flag),
            "Warn",
        )
        return default

    print("")
    print("Versiones de {} configuradas:".format(label))
    for i, v in enumerate(versions):
        print("  [{}] {}".format(i + 1, format_tool_entry(v)))
    if allow_all:
        print("  [A] Todas")

    while True:
        answer = input("Version de {} a usar [Enter = {}]: ".format(label, default.name))
        if not answer:
            return default
        if allow_all and answer.strip().lower() in ("a", "all", "todas"):
            return valid
        pick = None
        if answer.isdigit() and 1 <= int(answer) <= len(versions):
            pick = versions[int(answer) - 1]
        else:
            pick = find_tool_version(versions, answer)
        if pick and pick.valid:
            return pick
        ui.write_log("Opcion invalida o la version no existe en disco.", "Warn")
