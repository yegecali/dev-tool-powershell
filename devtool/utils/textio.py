"""Utilidades de texto: entrada (texto/archivo), Base64 y copia al portapapeles.

Equivalente a partes de lib/utils/Encoding.ps1.
"""

import base64
import shutil
import subprocess
import sys
from typing import Optional

from devtool.core import ui
from devtool.core.errors import UsageError

_ENCODING_ALIASES = {
    "": "utf-8", "utf8": "utf-8", "utf-8": "utf-8",
    "ascii": "ascii",
    "unicode": "utf-16", "utf16": "utf-16", "utf-16": "utf-16",
    "latin1": "iso-8859-1", "iso-8859-1": "iso-8859-1",
}


def resolve_encoding(name: Optional[str]) -> str:
    key = (name or "").lower()
    return _ENCODING_ALIASES.get(key, name or "utf-8")


def get_input_bytes(text: Optional[str], input_file: Optional[str], encoding: Optional[str]) -> bytes:
    if input_file:
        with open(input_file, "rb") as fh:
            return fh.read()
    if not text:
        raise UsageError('Falta la entrada: usa -Text "..." o -InputFile <archivo> (o envialo por pipeline).')
    return text.encode(resolve_encoding(encoding))


def get_input_text(text: Optional[str], input_file: Optional[str], encoding: Optional[str]) -> str:
    if input_file:
        return get_input_bytes(None, input_file, encoding).decode(resolve_encoding(encoding)).strip()
    if not text:
        raise UsageError('Falta la entrada: usa -Text "..." o -InputFile <archivo> (o envialo por pipeline).')
    return text


def to_base64_text(data: bytes, url_safe: bool = False) -> str:
    b64 = base64.b64encode(data).decode("ascii")
    if url_safe:
        b64 = b64.rstrip("=").replace("+", "-").replace("/", "_")
    return b64


def from_base64_text(value: str) -> bytes:
    clean = "".join(value.split())
    clean = clean.replace("-", "+").replace("_", "/")
    pad = len(clean) % 4
    if pad == 2:
        clean += "=="
    elif pad == 3:
        clean += "="
    elif pad == 1:
        raise Exception("Base64 invalido: la longitud no es valida.")
    try:
        return base64.b64decode(clean)
    except Exception as exc:
        raise Exception("Base64 invalido: {}".format(exc))


def paste_from_clipboard() -> str:
    """Lee el portapapeles de Windows (CF_UNICODETEXT) via user32/kernel32. Sin dependencias de
    terceros. Equivalente a Get-Clipboard -Raw. Devuelve "" si esta vacio o no es texto."""
    if sys.platform != "win32":
        return ""
    import ctypes

    CF_UNICODETEXT = 13
    user32 = ctypes.windll.user32
    kernel32 = ctypes.windll.kernel32
    if not user32.OpenClipboard(0):
        return ""
    try:
        handle = user32.GetClipboardData(CF_UNICODETEXT)
        if not handle:
            return ""
        locked = kernel32.GlobalLock(handle)
        if not locked:
            return ""
        try:
            value = ctypes.wstring_at(locked)
        finally:
            kernel32.GlobalUnlock(handle)
        return value or ""
    finally:
        user32.CloseClipboard()


def copy_to_clipboard(value: str) -> bool:
    """Best-effort: clip.exe en Windows. En otros sistemas, no hace nada (y lo dice)."""
    if shutil.which("clip"):
        try:
            subprocess.run(["clip"], input=value.encode("utf-16-le"), check=True)
            return True
        except Exception:
            return False
    return False


def write_util_result(value: str, copy: bool = False, out_file: Optional[str] = None) -> str:
    if out_file:
        with open(out_file, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(value)
        ui.write_log("Guardado en {}".format(out_file), "Ok")
    if copy:
        if copy_to_clipboard(value):
            ui.write_log("Copiado al portapapeles.", "Ok")
        else:
            ui.write_log("No se pudo copiar al portapapeles en este sistema.", "Warn")
    return value
