"""Lectura de configuracion JSON y rutas. Equivalente a lib/core/Config.ps1."""

import json
import os
from typing import Any, List, Optional

from devtool.core.errors import UsageError


def read_json_file(path: str) -> Any:
    if not os.path.exists(path):
        raise Exception("No existe el archivo: {}".format(path))
    try:
        with open(path, "r", encoding="utf-8") as fh:
            return json.load(fh)
    except json.JSONDecodeError as exc:
        raise Exception("JSON invalido en '{}': {}".format(path, exc))


def get_config_value(obj: Any, path: str, default: Any = None) -> Any:
    current = obj
    for part in path.split("."):
        if current is None or not isinstance(current, dict) or part not in current:
            return default
        current = current[part]
    if current is None or (isinstance(current, str) and current.strip() == ""):
        return default
    return current


def resolve_config_path(path: Optional[str], base_dir: str) -> Optional[str]:
    if not path:
        return None
    expanded = os.path.expandvars(path)
    if not os.path.isabs(expanded):
        expanded = os.path.join(base_dir, expanded)
    return os.path.normpath(expanded)


def read_value_file(path: str, what: str) -> List[str]:
    if not os.path.isfile(path):
        raise UsageError("No existe el archivo de {} : {}".format(what, path))
    with open(path, "r", encoding="utf-8") as fh:
        values = [line.strip() for line in fh if line.strip() != ""]
    if not values:
        raise UsageError("El archivo de {} esta vacio: {}".format(what, path))
    return values


def split_list_argument(values: List[str]) -> List[str]:
    out = []
    for v in values:
        for part in str(v).replace(";", ",").split(","):
            part = part.strip()
            if part:
                out.append(part)
    return out


def to_port_list(values: List[str]) -> List[int]:
    ports = []
    for item in split_list_argument(values):
        for part in item.split():
            if not part:
                continue
            if not part.isdigit() or not (1 <= int(part) <= 65535):
                raise UsageError("Puerto invalido: '{}' (1-65535).".format(part))
            ports.append(int(part))
    return ports
