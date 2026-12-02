"""Salida en consola: iconos (emoji o texto), write_log y formato de duraciones.

Equivalente a lib/core/Ui.ps1. Sin dependencias de color (colorama no viene con Python estandar);
el texto se emite plano para que funcione igual en cmd.exe, PowerShell o una terminal CI.
"""

import os
from datetime import timedelta
from typing import Dict

from devtool.core import log as devlog

_EMOJI_ICONS: Dict[str, str] = {
    "Ok": "✅", "Error": "❌", "Warn": "⚠️", "Step": "\U0001F539", "Info": " ",
    "Run": "▶️", "Http": "\U0001F310", "Launch": "\U0001F680", "Tool": "\U0001F6E0️",
    "Hint": "\U0001F4A1", "Time": "⏱️", "Skip": "⏭️", "Neutral": "⚪",
    "Log": "\U0001F4C4", "Party": "\U0001F389",
}
_ASCII_ICONS: Dict[str, str] = {
    "Ok": "[OK]", "Error": "[ERROR]", "Warn": "[!]", "Step": "==>", "Info": "  ",
    "Run": ">", "Http": ">", "Launch": ">", "Tool": "#", "Hint": "->", "Time": "", "Skip": "[--]", "Neutral": "[ ]",
    "Log": "", "Party": "[OK]",
}

_use_emoji = False


def initialize_ui(no_emoji: bool = False) -> None:
    global _use_emoji
    forced = os.environ.get("DEVTOOL_EMOJI")
    capable = bool(os.environ.get("WT_SESSION") or os.environ.get("TERM_PROGRAM") == "vscode" or os.environ.get("ConEmuANSI") == "ON")
    if no_emoji or forced == "0":
        _use_emoji = False
    elif forced == "1":
        _use_emoji = True
    else:
        _use_emoji = capable


def get_icon(name: str) -> str:
    return (_EMOJI_ICONS if _use_emoji else _ASCII_ICONS).get(name, "")


def write_log(message: str, level: str = "Info") -> None:
    print("{} {}".format(get_icon(level), message))
    devlog.add_log_line("{} {:<5} {}".format(_now(), level.upper(), message))


def _now() -> str:
    import time
    return time.strftime("%H:%M:%S")


def format_duration(elapsed: timedelta) -> str:
    total_seconds = elapsed.total_seconds()
    if total_seconds < 1:
        return "{}ms".format(int(elapsed.total_seconds() * 1000))
    if total_seconds < 60:
        return "{:.1f}s".format(total_seconds)
    minutes = int(total_seconds // 60)
    seconds = int(total_seconds % 60)
    return "{}m {}s".format(minutes, seconds)


def format_relative_time(span: timedelta) -> str:
    s = abs(span.total_seconds())
    if s < 60:
        text = "{}s".format(int(s))
    elif s < 3600:
        text = "{}m {}s".format(int(s // 60), int(s) % 60)
    elif s < 86400:
        text = "{}h {}m".format(int(s // 3600), int(s // 60) % 60)
    else:
        text = "{}d {}h".format(int(s // 86400), int(s // 3600) % 24)
    return ("en " + text) if span.total_seconds() >= 0 else ("hace " + text)
