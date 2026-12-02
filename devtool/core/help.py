"""Ayuda generada desde el registro (Help, -Help, Help -Json). Equivalente a lib/registry/Help.ps1."""

from itertools import groupby
from typing import Optional

from devtool.core.registry import COMMANDS, DEVTOOL_VERSION, GLOBAL_PARAMS, Action, Command, Param, get_action, get_command, register_command, register_global_params


def format_param_usage(p: Param) -> str:
    if p.type == "switch":
        value = ""
    elif p.type == "int":
        value = " <n>"
    elif p.type == "int[]":
        value = " <n,n>"
    elif p.type == "string[]":
        value = " <texto>" if p.no_split else " <a,b>"
    else:
        value = " {}".format("|".join(p.values)) if p.values else " <texto>"
    usage = "-{}{}".format(p.name, value)
    return usage if p.required else "[{}]".format(usage)


def show_help(command_name: Optional[str] = None, action_name: Optional[str] = None) -> None:
    if not command_name:
        print("")
        print("dev-tool {} (Python)".format(DEVTOOL_VERSION))
        print("Uso: dev-tool <Comando> [Accion] [-Parametro valor ...] [opciones globales]")
        commands_by_group = sorted(COMMANDS.values(), key=lambda c: c.group)
        for group, items in groupby(commands_by_group, key=lambda c: c.group):
            print("")
            print("  {}".format(group))
            for c in items:
                acts = [a.name for a in c.actions if a.name]
                print("    {:<12} {}".format(c.name, c.help))
                if acts:
                    print("    {:<12} {}".format("", " | ".join(acts)))
        print("")
        print("  Opciones globales")
        for g in GLOBAL_PARAMS:
            print("    {:<28} {}".format(format_param_usage(g).strip("[]"), g.help))
        print("")
        print("  Detalle de un comando: dev-tool Help <Comando>   |   catalogo JSON: dev-tool Help -Json")
        return

    cmd = get_command(command_name)
    if not cmd:
        from devtool.core.errors import UsageError

        raise UsageError("Comando desconocido: '{}'.".format(command_name))
    print("")
    print("{}: {}".format(cmd.name, cmd.help))
    actions = [get_action(cmd, action_name)] if action_name else list(cmd.actions)
    for a in actions:
        if not a:
            from devtool.core.errors import UsageError

            raise UsageError("Accion desconocida: '{}'.".format(action_name))
        usage = " ".join(
            ["dev-tool {}{}".format(cmd.name, (" " + a.name) if a.name else "")] + [format_param_usage(p) for p in a.params]
        )
        print("")
        print("  {}".format(usage))
        print("    {}  [{}]".format(a.help, a.effect))
        for p in a.params:
            extra = []
            if p.default is not None and str(p.default) != "":
                extra.append("default: {}".format(p.default))
            if p.alias:
                extra.append("alias: -{}".format(", -".join(p.alias)))
            suffix = " ({})".format("; ".join(extra)) if extra else ""
            print("      -{:<18} {}{}".format(p.name, p.help, suffix))
        for e in a.examples:
            print("      > {}".format(e))


def get_catalog() -> dict:
    def to_param(p: Param) -> dict:
        return {
            "name": p.name, "type": p.type, "required": p.required, "values": p.values, "default": p.default,
            "help": p.help, "alias": p.alias, "pipeline": p.pipeline,
        }

    return {
        "version": DEVTOOL_VERSION,
        "usage": "dev-tool <Comando> [Accion] [-Parametro valor ...]",
        "globals": [to_param(g) for g in GLOBAL_PARAMS],
        "commands": [
            {
                "name": c.name, "help": c.help, "group": c.group, "hasMenu": c.menu is not None,
                "actions": [
                    {
                        "name": a.name, "help": a.help, "effect": a.effect, "examples": a.examples,
                        "params": [to_param(p) for p in a.params],
                    }
                    for a in c.actions
                ],
            }
            for c in COMMANDS.values()
        ],
    }


def _register_help_command() -> None:
    register_global_params([
        Param("Json", type="switch", help="Resultado JSON como ultima linea (implica -NonInteractive)"),
        Param("ResultFile", help="Guardar el resultado JSON en un archivo"),
        Param("NonInteractive", type="switch", help="Nunca preguntar (automatico si la entrada esta redirigida)"),
        Param("DryRun", type="switch", help="Mostrar lo que haria sin modificar nada"),
        Param("Quiet", type="switch", help="No mostrar cada comando externo (igual van al log)"),
        Param("NoEmoji", type="switch", help="Salida en texto plano"),
        Param("Help", type="switch", help="Ayuda del comando o accion indicados"),
        Param("ConfigPath", help="settings.json alternativo"),
        Param("DomainsPath", help="domains.json alternativo"),
        Param("ProfilesConfigPath", help="profiles.json alternativo"),
        Param("RedisConfigPath", help="redis.json alternativo"),
        Param("KafkaConfigPath", help="kafka.json alternativo"),
        Param("H2ConfigPath", help="h2.json alternativo"),
        Param("JarsConfigPath", help="jars.json alternativo"),
        Param("JiraConfigPath", help="jira.json alternativo"),
        Param("ConfluenceConfigPath", help="confluence.json alternativo"),
    ])
    register_command(
        Command(
            name="Help",
            help="Ayuda: dev-tool Help [Comando [Accion]] (con -Json devuelve el catalogo)",
            group="dev-tool",
            actions=[Action(name="", help="Muestra la ayuda generada desde el registro de comandos", run=lambda p, ctx: show_help())],
        )
    )


_register_help_command()
