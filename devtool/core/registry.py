"""Registro de comandos: cada modulo declara sus comandos, acciones y parametros.

Equivalente a lib/registry/Registry.ps1. Un modulo de comandos (ver devtool/commands/*.py) llama a
register_command() al importarse; cli.py importa todos los modulos de comandos antes de resolver
la invocacion, igual que Loader.ps1 carga los *Commands.ps1 en orden.
"""

from dataclasses import dataclass, field
from typing import Any, Callable, Dict, List, Optional

DEVTOOL_VERSION = "1.0.0"


@dataclass
class Param:
    name: str
    type: str = "string"  # string | int | switch | string[] | int[]
    required: bool = False
    values: Optional[List[str]] = None
    case_sensitive: bool = False
    default: Any = None
    help: str = ""
    alias: List[str] = field(default_factory=list)
    secret: bool = False
    pipeline: bool = False
    no_split: bool = False  # string[]: no separar por comas (texto libre)


@dataclass
class Action:
    name: str
    help: str = ""
    params: List[Param] = field(default_factory=list)
    run: Optional[Callable[[Dict[str, Any], Any], Any]] = None
    steps: Optional[List[Dict[str, Any]]] = None  # [{"name": str, "run": callable(p, ctx, state)}]
    effect: str = "read"  # read | write | window | interactive
    display: str = "none"  # raw | none
    examples: List[str] = field(default_factory=list)

    def __post_init__(self):
        if self.run is None and not self.steps:
            raise ValueError("Accion '{}' sin run ni steps.".format(self.name))


@dataclass
class Command:
    name: str
    help: str = ""
    actions: List[Action] = field(default_factory=list)
    menu: Optional[Callable[[Any], None]] = None
    needs_settings: bool = False
    group: str = "General"


COMMANDS: "Dict[str, Command]" = {}
GLOBAL_PARAMS: List[Param] = []


def register_global_params(params: List[Param]) -> None:
    # Muta la lista en el lugar (no la reasigna): parser.py y help.py la importan con
    # "from devtool.registry import GLOBAL_PARAMS" y guardan su propia referencia al objeto: si aqui
    # se reasignara (GLOBAL_PARAMS = list(params)), esos modulos seguirian viendo la lista vacia original.
    GLOBAL_PARAMS.clear()
    GLOBAL_PARAMS.extend(params)


def register_command(command: Command) -> None:
    COMMANDS[command.name] = command


def get_command(name: str) -> Optional[Command]:
    for key, cmd in COMMANDS.items():
        if key == name:
            return cmd
    return None


def get_action(command: Command, name: str) -> Optional[Action]:
    for action in command.actions:
        if action.name == name:
            return action
    return None
