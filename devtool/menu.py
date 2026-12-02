"""Menu interactivo: `dev-tool` sin argumentos. Equivalente a lib/menu/MenuCore.ps1 + MainMenu.ps1 +
ServiceMenus.ps1/UtilMenus.ps1/AtlassianMenus.ps1, pero generico: en vez de un submenu a mano por cada
area, arma las opciones dinamicamente desde el registro de comandos (COMMANDS), igual que ya hace
`Help`/el parser para validar argumentos. Asi cualquier comando nuevo registrado aparece solo en el
menu sin tener que escribir un submenu nuevo para cada uno.
"""

import time
from typing import Any, Dict, List, Optional

from devtool.core import steps as devsteps
from devtool.core import ui
from devtool.core.registry import COMMANDS, Action, Command, Param


def read_menu_choice(title: str, options: List[str], back: str = "Volver") -> int:
    while True:
        print("")
        print("{} {}".format(ui.get_icon("Tool"), title))
        for i, opt in enumerate(options):
            print("  [{}] {}".format(i + 1, opt))
        print("  [0] {}".format(back))
        raw = input("Opcion: ").strip()
        try:
            n = int(raw)
        except ValueError:
            n = -1
        if 0 <= n <= len(options):
            return n
        ui.write_log("Opcion invalida.", "Warn")


def read_menu_value(prompt: str, default: Any = None) -> Optional[str]:
    label = "{} [{}]".format(prompt, default) if default not in (None, "") else prompt
    v = input("{}: ".format(label)).strip()
    return v if v else default


def read_menu_yesno(prompt: str) -> bool:
    v = input("{} (s/N): ".format(prompt)).strip().lower()
    return v in ("s", "si", "y", "yes")


def _prompt_param(param: Param) -> Any:
    if param.type == "switch":
        return read_menu_yesno(param.help or param.name)
    label = param.help or param.name
    if param.values:
        label = "{} ({})".format(label, "/".join(param.values))
    default = param.default
    raw = read_menu_value("-{} {}".format(param.name, label), default)
    if raw in (None, ""):
        return None
    if param.type in ("string[]", "int[]") and not param.no_split:
        parts = [x.strip() for x in str(raw).split(",") if x.strip()]
        return [int(x) for x in parts] if param.type == "int[]" else parts
    if param.type == "int":
        return int(raw)
    return raw


def _run_action_from_menu(command: Command, action: Action, ctx: Dict[str, Any]) -> None:
    if action.effect == "interactive":
        ui.write_log(
            "'{} {}' necesita hacerse fuera del menu (modo interactivo propio). Revisa Help para la "
            "alternativa.".format(command.name, action.name),
            "Warn",
        )
        return
    params: Dict[str, Any] = {}
    for param in action.params:
        try:
            value = _prompt_param(param)
        except (KeyboardInterrupt, EOFError):
            print("")
            ui.write_log("Cancelado.", "Warn")
            return
        if value in (None, "") and param.required:
            ui.write_log("'{}' es obligatorio.".format(param.name), "Warn")
            return
        if value not in (None, ""):
            params[param.name] = value

    devsteps.STEPS.clear()
    label = "{} {}".format(command.name, action.name) if action.name else command.name
    start = time.monotonic()
    try:
        if action.steps:
            state: Dict[str, Any] = {}
            for step in action.steps:
                devsteps.invoke_step(step["name"], step["run"], (params, ctx, state))
        else:
            result = devsteps.invoke_step(label, action.run, (params, ctx))
            if action.display == "raw" and result is not None:
                items = result if isinstance(result, list) else [result]
                for item in items:
                    print(item if isinstance(item, str) else item)
        elapsed = time.monotonic() - start
        from datetime import timedelta

        print("{} Listo ({})".format(ui.get_icon("Ok"), ui.format_duration(timedelta(seconds=elapsed))))
    except Exception as exc:  # noqa: BLE001 - un error en el menu no debe sacar a la persona del menu
        print("")
        print("{} Error en '{}': {}".format(ui.get_icon("Error"), label, exc))
    input("\nEnter para continuar: ")


def _show_action_menu(command: Command, ctx: Dict[str, Any]) -> None:
    actions = [a for a in command.actions]
    while True:
        labels = ["{}  - {}".format(a.name or "(default)", a.help) for a in actions]
        choice = read_menu_choice(command.name, labels)
        if choice == 0:
            return
        _run_action_from_menu(command, actions[choice - 1], ctx)


def show_main_menu(ctx: Dict[str, Any]) -> None:
    commands = sorted(COMMANDS.values(), key=lambda c: (c.group, c.name))
    while True:
        labels = ["[{}] {} - {}".format(c.group, c.name, c.help) for c in commands]
        choice = read_menu_choice("dev-tool", labels, back="Salir")
        if choice == 0:
            return
        try:
            _show_action_menu(commands[choice - 1], ctx)
        except (KeyboardInterrupt, EOFError):
            print("")
            return
