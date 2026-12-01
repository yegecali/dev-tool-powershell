"""Log diario en %LOCALAPPDATA%\\dev-tool\\logs (se conservan 14 dias).

Equivalente a lib/core/Log.ps1. Si esa carpeta no se puede crear o escribir (permisos, antivirus/EDR
corporativo bloqueando la escritura), se intenta %TEMP%\\dev-tool\\logs como respaldo; si tampoco
funciona, el motivo queda en `log_init_error` en vez de perderse en silencio.
"""

import os
import tempfile
import time
from pathlib import Path
from typing import Optional

log_file: Optional[Path] = None
log_init_error: Optional[str] = None

_RETENTION_DAYS = 14


def _local_appdata_logs() -> Path:
    base = os.environ.get("LOCALAPPDATA") or os.path.join(str(Path.home()), "AppData", "Local")
    return Path(base) / "dev-tool" / "logs"


def _temp_logs() -> Path:
    base = os.environ.get("TEMP") or os.environ.get("TMP") or tempfile.gettempdir()
    return Path(base) / "dev-tool" / "logs"


def _init_at(directory: Path, command_line: str) -> None:
    global log_file
    directory.mkdir(parents=True, exist_ok=True)
    log_file = directory / (time.strftime("%Y-%m-%d") + ".log")
    cutoff = time.time() - _RETENTION_DAYS * 86400
    for old in directory.glob("*.log"):
        try:
            if old.stat().st_mtime < cutoff:
                old.unlink()
        except OSError:
            pass
    add_log_line("")
    add_log_line("===== {}  {}".format(time.strftime("%H:%M:%S"), command_line))


def initialize_log(command_line: str) -> None:
    """Intenta %LOCALAPPDATA%\\dev-tool\\logs y, si falla, %TEMP%\\dev-tool\\logs."""
    global log_file, log_init_error
    log_file = None
    log_init_error = None
    primary = _local_appdata_logs()
    try:
        _init_at(primary, command_line)
        return
    except OSError as exc:
        primary_error = str(exc)

    fallback = _temp_logs()
    try:
        _init_at(fallback, command_line)
    except OSError as exc:
        log_file = None
        log_init_error = (
            "No se pudo escribir el log ni en '{}' ({}) ni en '{}' ({}). Puede ser un antivirus/EDR "
            "corporativo (CrowdStrike, Defender, etc.) bloqueando la escritura en esas carpetas.".format(
                primary, primary_error, fallback, exc
            )
        )


def add_log_line(text: str) -> None:
    if not log_file:
        return
    try:
        with open(log_file, "a", encoding="utf-8", newline="\n") as fh:
            fh.write(text + "\n")
    except OSError:
        pass
