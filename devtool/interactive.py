"""Modo no interactivo (agentes/CI). Equivalente a lib/core/Interactive.ps1 (la parte de deteccion;
New-UsageError/New-DevToolError viven en devtool/errors.py)."""

import os
import sys


def test_non_interactive_session(requested: bool = False) -> bool:
    if requested or os.environ.get("DEVTOOL_NONINTERACTIVE") == "1":
        return True
    if os.environ.get("DEVTOOL_NONINTERACTIVE") == "0":
        return False
    try:
        return not sys.stdin.isatty()
    except Exception:
        return True
