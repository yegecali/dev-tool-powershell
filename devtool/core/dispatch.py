"""Despachador de acciones: ejecuta una `Action` del registro (run o steps) y devuelve un resultado
estructurado (data + error), sin tocar la terminal ni el formato de salida (eso es decision de cada
caller: la CLI en devtool/cli.py imprime y arma el JSON; un futuro servidor MCP podria llamar
dispatch_action() directo y devolver data/error tal cual, sin pasar por texto de linea de comandos).

Se extrajo de devtool/cli.py (antes la logica vivia inline en main()) para poder reusarla sin
reconstruir el flujo completo de consola -- ver devtool/cli.py y MIGRATION_PYTHON.md.
"""

import re
from dataclasses import dataclass
from typing import Any, Dict, List, Optional

from devtool.core import steps as devsteps
from devtool.core.errors import DevToolError, ErrorWithData, UsageError, get_error_hint
from devtool.core.registry import Action


@dataclass
class DispatchOutcome:
    data: Any = None
    error: Optional[Dict[str, Any]] = None  # mismo esquema que result["error"] del contrato JSON, o None si ok
    step: Optional[str] = None  # nombre del paso donde fallo (o None si no fallo / no aplica)
    exception: Optional[Exception] = None  # la excepcion original, solo para que el caller la reporte en consola


def _merge_step_data(results: List[Any]) -> Any:
    with_data = [d for d in results if d is not None]
    if not with_data:
        return None
    if len(with_data) == 1:
        return with_data[0]
    return with_data


def build_error_info(exc: Exception, step: Optional[str], data: Any = None) -> Dict[str, Any]:
    msg = str(exc)
    is_usage = isinstance(exc, UsageError) or bool(re.match(r"^Falta |no valida: ", msg))
    error_code = exc.code if isinstance(exc, DevToolError) else None
    failure = devsteps.last_failure
    return {
        "kind": "usage" if is_usage else "error",
        "code": error_code,
        "message": msg,
        "step": step,
        "hint": get_error_hint(msg + " " + (" ".join(failure.output) if failure else "")),
        "failedCommand": failure.command if failure else None,
        "failedExit": failure.exit_code if failure else None,
        "failedOutput": [line for line in failure.output if line.strip()][-15:] if failure else None,
    }


def dispatch_action(command_name: str, action: Action, params: Dict[str, Any], ctx: Any) -> DispatchOutcome:
    """Ejecuta `action.run(params, ctx)`, o cada paso de `action.steps` en orden (con un `state` dict
    compartido entre pasos), cronometrando cada uno con devsteps.invoke_step. Nunca levanta: cualquier
    excepcion se captura y se devuelve como DispatchOutcome.error (mismo esquema que error.* del
    contrato JSON de AGENTS.md), para que el caller decida como reportarla (consola, JSON, MCP...)."""
    label = "{} {}".format(command_name, action.name) if action.name else command_name
    current_step: Optional[str] = None
    try:
        if action.steps:
            state: Dict[str, Any] = {}
            results = []
            for step in action.steps:
                current_step = step["name"]
                results.append(devsteps.invoke_step(step["name"], step["run"], (params, ctx, state)))
            data = _merge_step_data(results)
        else:
            current_step = label
            result = devsteps.invoke_step(label, action.run, (params, ctx))
            data = _merge_step_data([result])
        return DispatchOutcome(data=data, step=None)
    except ErrorWithData as exc:
        return DispatchOutcome(data=exc.data, error=build_error_info(exc, current_step), step=current_step, exception=exc)
    except Exception as exc:  # noqa: BLE001 - se reclasifica por tipo dentro de _build_error
        return DispatchOutcome(data=None, error=build_error_info(exc, current_step), step=current_step, exception=exc)
