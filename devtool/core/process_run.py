"""Ejecucion de comandos externos: muestra el comando (sin secretos), su resultado y su duracion.

Equivalente a lib/core/Process.ps1. Start-Detached / Start-ConsoleWindow (ventanas para servicios
interactivos) todavia no se migran: se agregan cuando se porten los comandos de servicios
(Redis/Kafka/H2), que son quienes los usan.
"""

import re
import subprocess
import time
from dataclasses import dataclass
from typing import List, Optional, Sequence

from devtool.core import runtime, steps, ui
from devtool.core.log import add_log_line

# Argumentos cuyo valor siguiente es un secreto y no se muestra.
SECRET_ARGS = ["-storepass", "-keypass", "-password", "-tcpPassword", "-a", "--requirepass", "-webAdminPassword"]

_PICKED_UP_RE = re.compile(r"^Picked up (JAVA_TOOL_OPTIONS|_JAVA_OPTIONS):")


@dataclass
class NativeResult:
    exit_code: int
    output: List[str]


@dataclass
class LastFailure:
    command: str
    exit_code: int
    output: List[str]


def format_command_line(file_path: str, args: Sequence[str] = ()) -> str:
    import os

    parts = [os.path.basename(file_path)]
    hide = False
    for a in args:
        text = str(a)
        if hide:
            parts.append("****")
        elif re.search(r"\s", text) or text == "":
            parts.append('"{}"'.format(text))
        else:
            parts.append(text)
        hide = text in SECRET_ARGS
    return " ".join(parts)


def write_command_start(icon: str, text: str) -> None:
    add_log_line("      " + text)
    if not runtime.quiet:
        print("   {} {}".format(ui.get_icon(icon), text))


def write_command_end(success: bool, elapsed_seconds: float, detail: str = "", expected: bool = False) -> None:
    from datetime import timedelta

    duration = ui.format_duration(timedelta(seconds=elapsed_seconds))
    suffix = "{}, {}".format(detail, duration) if detail else duration
    if success:
        icon, word = "Ok", "OK"
    elif expected:
        icon, word = "Neutral", "sin resultado"
    else:
        icon, word = "Error", "FALLO"
    add_log_line("        -> {} ({})".format(word, suffix))
    if not runtime.quiet or (not success and not expected):
        print("      {} {} ({})".format(ui.get_icon(icon), word, suffix))


def run_native(
    file_path: str,
    args: Sequence[str] = (),
    allow_failure: bool = False,
    silent: bool = False,
) -> NativeResult:
    """Ejecuta un ejecutable nativo capturando stdout+stderr combinados.

    allow_failure: un exit code distinto de 0 es un resultado esperado (p.ej. "no existe"), no se
    guarda en steps.last_failure para el reporte de errores.
    """
    display = format_command_line(file_path, args)
    if not silent:
        write_command_start("Run", display)
    start = time.monotonic()
    try:
        proc = subprocess.run(
            [file_path, *[str(a) for a in args]],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )
        code = proc.returncode
        output = proc.stdout.splitlines() if proc.stdout else []
    except FileNotFoundError as exc:
        code = 127
        output = [str(exc)]
    elapsed = time.monotonic() - start

    # Java avisa en stderr cuando JAVA_TOOL_OPTIONS esta definida (truststore de usuario): no es la salida real.
    output = [line for line in output if not _PICKED_UP_RE.match(line)]

    if code != 0:
        for line in output[-40:]:
            add_log_line("        | " + line)
        if not allow_failure:
            steps.last_failure = LastFailure(command=display, exit_code=code, output=output)

    if not silent:
        write_command_end(code == 0, elapsed, "exit {}".format(code), expected=allow_failure)

    return NativeResult(exit_code=code, output=output)
