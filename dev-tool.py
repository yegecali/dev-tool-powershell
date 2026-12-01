#!/usr/bin/env python3
"""dev-tool (Python): se puede correr directo (python dev-tool.py <Comando> ...) sin instalar nada,
o instalar el paquete (pip install -e .) para tener el comando `dev-tool` en el PATH (ver
pyproject.toml y MIGRATION_PYTHON.md)."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from devtool.cli import run  # noqa: E402

if __name__ == "__main__":
    run()
