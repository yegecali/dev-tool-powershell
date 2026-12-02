"""Parser de argumentos: valida los argumentos crudos contra el registro (nombres, tipos, valores
permitidos, requeridos). Un error de invocacion es un error de uso (exit 2).

Equivalente a lib/registry/Parser.ps1.
"""

import re
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional

from devtool.core.errors import UsageError
from devtool.core.registry import GLOBAL_PARAMS, Action, Command, Param, get_action, get_command

_OPTION_TOKEN = re.compile(r"^-[A-Za-z][\w-]*:?")


def is_option_token(token: Any) -> bool:
    return isinstance(token, str) and bool(_OPTION_TOKEN.match(token))


def find_param_spec(specs: List[Param], name: str) -> Optional[Param]:
    for spec in specs:
        if spec.name == name or name in spec.alias:
            return spec
    return None


def to_switch_value(raw: Any, name: str) -> bool:
    if isinstance(raw, bool):
        return raw
    text = str(raw).strip().lower()
    if text in ("true", "$true", "1", "yes", "si"):
        return True
    if text in ("false", "$false", "0", "no"):
        return False
    raise UsageError("Valor invalido para -{}: '{}' (usa true o false).".format(name, raw))


def to_param_value(spec: Param, raw: Any) -> Any:
    is_list_type = spec.type.endswith("[]")
    raw_items = raw if isinstance(raw, (list, tuple)) else [raw]
    if is_list_type:
        items: List[str] = []
        for r in raw_items:
            if isinstance(r, str) and not spec.no_split:
                items.extend(part.strip() for part in r.split(",") if part.strip() != "")
            else:
                items.append(r)
    else:
        if len(raw_items) > 1:
            raise UsageError("-{} admite un solo valor.".format(spec.name))
        items = list(raw_items)

    converted = []
    for item in items:
        if spec.type.startswith("int"):
            try:
                converted.append(int(str(item)))
            except ValueError:
                raise UsageError("-{} debe ser un numero entero (recibido: '{}').".format(spec.name, item))
        else:
            text = str(item)
            if spec.values:
                match = [v for v in spec.values if v == text]
                if not match:
                    match = [v for v in spec.values if v.lower() == text.lower()]
                if not match:
                    raise UsageError(
                        "Valor invalido para -{}: '{}'. Permitidos: {}.".format(spec.name, text, ", ".join(spec.values))
                    )
                text = match[0]
            converted.append(text)

    return converted if is_list_type else converted[0]


@dataclass
class Invocation:
    command: Optional[Command] = None
    action: Optional[Action] = None
    params: Dict[str, Any] = field(default_factory=dict)
    globals: Dict[str, Any] = field(default_factory=dict)
    command_name: Optional[str] = None
    action_name: Optional[str] = None


def _set_parsed_value(spec: Param, target: Dict[str, Any], tokens: List[str], index: List[int]) -> None:
    token = tokens[index[0]]
    stripped = token[1:] if token.startswith("-") else token
    parts = stripped.split(":", 1)
    has_colon = len(parts) == 2
    index[0] += 1
    if spec.type == "switch":
        if has_colon:
            if parts[1] != "":
                raw = parts[1]
            elif index[0] < len(tokens):
                raw = tokens[index[0]]
                index[0] += 1
            else:
                raw = True
            target[spec.name] = to_switch_value(raw, spec.name)
        else:
            target[spec.name] = True
        return
    if has_colon and parts[1] != "":
        raw = parts[1]
    else:
        if index[0] >= len(tokens):
            raise UsageError("Falta el valor de -{}.".format(spec.name))
        raw = tokens[index[0]]
        index[0] += 1
    target[spec.name] = to_param_value(spec, raw)


def _use_global_token(tokens: List[str], index: List[int], globals_dict: Dict[str, Any]) -> bool:
    token = tokens[index[0]]
    name = (token[1:] if token.startswith("-") else token).split(":", 1)[0]
    spec = find_param_spec(GLOBAL_PARAMS, name)
    if not spec:
        return False
    _set_parsed_value(spec, globals_dict, tokens, index)
    return True


def resolve_invocation(tokens: List[str], pipeline_input: Optional[List[Any]] = None) -> Invocation:
    pipeline_input = pipeline_input or []
    globals_dict: Dict[str, Any] = {}
    index = [0]
    positional: List[str] = []

    while index[0] < len(tokens) and len(positional) < 2:
        token = tokens[index[0]]
        if is_option_token(token):
            if _use_global_token(tokens, index, globals_dict):
                continue
            break
        positional.append(str(token))
        index[0] += 1
        if len(positional) == 1:
            cmd = get_command(positional[0])
            if cmd and not [a for a in cmd.actions if a.name != ""]:
                break

    result = Invocation(globals=globals_dict)
    if not positional:
        while index[0] < len(tokens):
            if is_option_token(tokens[index[0]]) and _use_global_token(tokens, index, globals_dict):
                continue
            raise UsageError("Argumento inesperado: '{}'. Indica un comando (dev-tool Help).".format(tokens[index[0]]))
        _fill_global_defaults(globals_dict)
        return result

    cmd = get_command(positional[0])
    if not cmd:
        from devtool.core.registry import COMMANDS

        raise UsageError("Comando desconocido: '{}'. Comandos: {}.".format(positional[0], ", ".join(COMMANDS.keys())))
    result.command = cmd
    result.command_name = cmd.name

    named = [a for a in cmd.actions if a.name != ""]
    if len(positional) >= 2:
        action = get_action(cmd, positional[1])
        if not action:
            raise UsageError(
                "Accion de {} no valida: '{}'. Usa: {}.".format(cmd.name, positional[1], ", ".join(a.name for a in named))
            )
        result.action = action
    elif not named:
        result.action = get_action(cmd, "")
    result.action_name = result.action.name if result.action else None

    specs = list(GLOBAL_PARAMS) + (list(result.action.params) if result.action else [])
    action_params: Dict[str, Any] = {}
    while index[0] < len(tokens):
        token = tokens[index[0]]
        if not is_option_token(token):
            raise UsageError("Argumento inesperado: '{}'. Los valores van despues de su parametro (-Nombre valor).".format(token))
        name = (token[1:] if token.startswith("-") else token).split(":", 1)[0]
        spec = find_param_spec(specs, name)
        if not spec:
            where = "{} {}".format(cmd.name, result.action.name) if result.action and result.action.name else cmd.name
            valid = ["-" + p.name for p in result.action.params] if result.action else []
            suffix = " Parametros validos: {}.".format(", ".join(valid)) if valid else ""
            raise UsageError("Parametro desconocido para '{}': -{}.{}".format(where, name, suffix))
        target = globals_dict if find_param_spec(GLOBAL_PARAMS, spec.name) else action_params
        _set_parsed_value(spec, target, tokens, index)

    if result.action:
        for p in result.action.params:
            if p.name not in action_params:
                if p.pipeline and pipeline_input:
                    action_params[p.name] = to_param_value(p, pipeline_input[-1])
                elif p.type == "switch":
                    action_params[p.name] = False
                else:
                    action_params[p.name] = p.default
            value = action_params.get(p.name)
            if p.required and (value is None or str(value) == ""):
                suffix = ": {}".format(p.help) if p.help else ""
                where = " {}".format(result.action.name) if result.action.name else ""
                raise UsageError("Falta -{} para '{}{}'{}.".format(p.name, cmd.name, where, suffix))

    _fill_global_defaults(globals_dict)
    result.params = action_params
    return result


def _fill_global_defaults(globals_dict: Dict[str, Any]) -> None:
    for g in GLOBAL_PARAMS:
        if g.name not in globals_dict:
            globals_dict[g.name] = False if g.type == "switch" else g.default
