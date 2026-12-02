"""Pasos de una accion: ejecucion cronometrada, pasos omitidos y resumen final.

Equivalente a lib/core/Steps.ps1.
"""

import time
from dataclasses import dataclass
from typing import Any, Callable, List, Optional

from devtool.core import ui

STEPS: List["Step"] = []
last_failure: Optional[Any] = None


@dataclass
class Step:
    name: str
    status: str = "Running"  # Running | Ok | Error | Skipped
    elapsed: float = 0.0


def invoke_step(name: str, body: Callable[..., Any], args: tuple = ()) -> Any:
    step = Step(name=name)
    STEPS.append(step)
    global last_failure
    last_failure = None
    start = time.monotonic()
    try:
        result = body(*args)
        step.status = "Ok"
        return result
    except Exception:
        step.status = "Error"
        raise
    finally:
        step.elapsed = time.monotonic() - start


def add_skipped_steps(names: List[str]) -> None:
    existing = {s.name for s in STEPS}
    for n in names:
        if n not in existing:
            STEPS.append(Step(name=n, status="Skipped"))


def write_step_summary() -> None:
    if len(STEPS) < 2:
        return
    line = "-" * 50
    print("")
    print("  " + line)
    print("  Resumen")
    for s in STEPS:
        if s.status == "Ok":
            icon, elapsed_text = "Ok", ui.format_duration(_as_timedelta(s.elapsed))
        elif s.status == "Error":
            icon, elapsed_text = "Error", ui.format_duration(_as_timedelta(s.elapsed))
        else:
            icon, elapsed_text = "Skip", "omitido"
        print("  {} {:<36} {}".format(ui.get_icon(icon), s.name, elapsed_text))
    print("  " + line)


def _as_timedelta(seconds: float):
    from datetime import timedelta

    return timedelta(seconds=seconds)
