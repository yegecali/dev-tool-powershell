"""Validador JSON Schema (subconjunto de draft-07). Equivalente a lib/diagnostics/ConfigSchema.ps1.

Las claves desconocidas se reportan como advertencia: suelen ser errores de tipeo.
"""

from typing import Any, Dict, List


def get_json_type_name(value: Any) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "boolean"
    if isinstance(value, int):
        return "integer"
    if isinstance(value, float):
        return "integer" if value.is_integer() else "number"
    if isinstance(value, str):
        return "string"
    if isinstance(value, list):
        return "array"
    if isinstance(value, dict):
        return "object"
    return "unknown"


def _add(issues: List[Dict[str, str]], path: str, level: str, message: str) -> None:
    issues.append({"path": path, "level": level, "message": message})


def test_json_against_schema(value: Any, schema: Any, path: str, issues: List[Dict[str, str]]) -> None:
    if schema is None:
        return

    expected = schema.get("type") if isinstance(schema, dict) else None
    if expected:
        actual = get_json_type_name(value)
        types = expected if isinstance(expected, list) else [expected]
        ok = actual in types or (actual == "integer" and "number" in types)
        if not ok:
            _add(issues, path, "error", "Se esperaba {} y hay {}.".format(" o ".join(types), actual))
            return

    enum = schema.get("enum") if isinstance(schema, dict) else None
    if enum and value is not None and value not in enum:
        _add(issues, path, "error", "Valor '{}' no permitido. Opciones: {}.".format(value, ", ".join(str(e) for e in enum)))

    if isinstance(value, str):
        min_length = schema.get("minLength")
        if min_length is not None and len(value) < int(min_length):
            _add(issues, path, "error", "Texto demasiado corto (minimo {}).".format(min_length))
        pattern = schema.get("pattern")
        if pattern:
            import re

            if not re.search(pattern, value):
                _add(issues, path, "error", "'{}' no cumple el formato esperado ({}).".format(value, pattern))

    if get_json_type_name(value) in ("integer", "number"):
        minimum = schema.get("minimum")
        maximum = schema.get("maximum")
        if minimum is not None and value < minimum:
            _add(issues, path, "error", "Valor {} menor que el minimo {}.".format(value, minimum))
        if maximum is not None and value > maximum:
            _add(issues, path, "error", "Valor {} mayor que el maximo {}.".format(value, maximum))

    if isinstance(value, list):
        min_items = schema.get("minItems")
        if min_items is not None and len(value) < int(min_items):
            _add(issues, path, "error", "Se esperaban al menos {} elemento(s).".format(min_items))
        items_schema = schema.get("items")
        for i, item in enumerate(value):
            test_json_against_schema(item, items_schema, "{}[{}]".format(path, i), issues)

    if get_json_type_name(value) == "object":
        props = schema.get("properties") if isinstance(schema, dict) else None
        required = schema.get("required") or []
        for r in required:
            if r not in value:
                _add(issues, "{}.{}".format(path, r), "error", "Falta la clave obligatoria '{}'.".format(r))
        additional = schema.get("additionalProperties") if isinstance(schema, dict) else None
        for name, sub_value in value.items():
            if name == "$schema":
                continue
            sub_schema = (props or {}).get(name)
            if sub_schema is not None:
                test_json_against_schema(sub_value, sub_schema, "{}.{}".format(path, name), issues)
                continue
            if isinstance(additional, dict):
                test_json_against_schema(sub_value, additional, "{}.{}".format(path, name), issues)
            elif additional is False:
                known = ", ".join((props or {}).keys())
                _add(issues, "{}.{}".format(path, name), "warning", "Clave desconocida '{}'. Validas: {}.".format(name, known))
