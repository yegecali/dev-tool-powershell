#!/usr/bin/env python3
"""dev-tool (Python): punto de entrada, ver MIGRATION_PYTHON.md para el estado de la migracion."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from devtool.cli import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
