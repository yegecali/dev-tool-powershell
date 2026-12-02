"""Modo no interactivo (agentes/CI). Equivalente a lib/core/Interactive.ps1 (la parte de deteccion;
New-UsageError/New-DevToolError viven en devtool/errors.py)."""

import os
import sys


def _stdin_is_redirected() -> bool:
    """En Windows, sys.stdin.isatty() puede dar True para NUL (o cualquier handle redirigido)
    por como el CRT implementa isatty(): no es confiable para detectar redireccion, a
    diferencia de [Console]::IsInputRedirected que usa la version PowerShell. Se usa
    GetConsoleMode (falla si el handle no es una consola real) y se cae a isatty() si no se
    puede usar ctypes (no Windows, o sin acceso a kernel32)."""
    if sys.platform == "win32":
        try:
            import ctypes

            handle = ctypes.windll.kernel32.GetStdHandle(-10)  # STD_INPUT_HANDLE
            mode = ctypes.c_uint32()
            ok = ctypes.windll.kernel32.GetConsoleMode(handle, ctypes.byref(mode))
            return not ok
        except Exception:
            pass
    try:
        return not sys.stdin.isatty()
    except Exception:
        return True


def test_non_interactive_session(requested: bool = False) -> bool:
    if requested or os.environ.get("DEVTOOL_NONINTERACTIVE") == "1":
        return True
    if os.environ.get("DEVTOOL_NONINTERACTIVE") == "0":
        return False
    return _stdin_is_redirected()


def assert_interactive(what: str, alternative: str = "") -> None:
    from devtool.core import runtime
    from devtool.core.errors import UsageError

    if runtime.non_interactive:
        alt = " {}".format(alternative) if alternative else ""
        raise UsageError("{} necesita a una persona y se esta ejecutando en modo no interactivo.{}".format(what, alt))
