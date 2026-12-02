"""Punto de entrada de dev-tool (Python). Equivalente a dev-tool.ps1.

Estado de la migracion: solo el nucleo (registro, parser, ayuda, log, errores) y el comando `Util`
estan migrados. Ver MIGRATION_PYTHON.md para lo que falta (Java/Maven, servicios, Jira/Confluence,
Git, Doctor...). Los comandos aun no migrados simplemente no existen todavia en este CLI.
"""

import json
import os
import re
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

from devtool.core import config as devconfig
from devtool.core import help as devhelp
from devtool.core import log as devlog
from devtool.core import runtime
from devtool.core import steps as devsteps
from devtool.core import ui
from devtool.core.errors import DevToolError, ErrorWithData, UsageError, get_error_hint
from devtool.core.interactive import test_non_interactive_session
from devtool.core.parser import Invocation, is_option_token, resolve_invocation
from devtool.core.registry import DEVTOOL_VERSION

# Importa los modulos de comandos para que se registren (equivalente a lib/Loader.ps1).
from devtool.commands import (  # noqa: F401
    config_commands,
    confluence_commands,
    dev_commands,
    doctor_commands,
    git_commands,
    h2_commands,
    java_commands,
    jars_commands,
    jira_commands,
    kafka_commands,
    port_commands,
    redis_commands,
    util_commands,
)

_ROOT = Path(__file__).resolve().parent.parent


def _test_raw_switch(raw_args: List[str], name: str) -> bool:
    pattern = re.compile(r"^-{}(:(true|\$true|1))?$".format(re.escape(name)), re.IGNORECASE)
    return any(isinstance(t, str) and pattern.match(t) for t in raw_args)


def _get_raw_value(raw_args: List[str], name: str) -> Optional[str]:
    target = "-{}".format(name).lower()
    for i in range(len(raw_args) - 1):
        if isinstance(raw_args[i], str) and raw_args[i].lower() == target:
            return raw_args[i + 1]
    return None


def _get_invocation_text(invocation: Optional[Invocation], raw_args: List[str]) -> str:
    if not invocation:
        return "dev-tool " + " ".join(str(t) for t in raw_args)
    secret_names = {p.name for p in invocation.action.params if p.secret} if invocation.action else set()
    is_jwt = invocation.command_name == "Util" and invocation.action_name == "Jwt"
    parts = ["dev-tool"]
    hide_next = False
    short_next = False
    for t in raw_args:
        text = str(t)
        if hide_next:
            parts.append("****")
            hide_next = False
            continue
        rendered = "'{}'".format(text) if (re.search(r"\s", text) or text == "") else text
        if short_next:
            raw = rendered.strip("'")
            parts.append("'{}...({} chars)'".format(raw[:12], len(raw)))
            short_next = False
            continue
        parts.append(rendered)
        m = re.match(r"^-([A-Za-z]\w*)$", text)
        if m:
            name = m.group(1)
            hide_next = name in secret_names
            short_next = is_jwt and name == "Text"
    return " ".join(parts)


def _merge_step_data(results: List[Any]) -> Any:
    with_data = [d for d in results if d is not None]
    if not with_data:
        return None
    if len(with_data) == 1:
        return with_data[0]
    return with_data


def _report_error(exc: Exception, context: Optional[str] = None) -> None:
    msg = str(exc)
    title = "ERROR en '{}'".format(context) if context else "ERROR"
    line = "=" * 60
    print("")
    print("  " + line)
    print("  {} {}".format(ui.get_icon("Error"), title))
    print("  " + line)
    print("  Detalle   : {}".format(msg))
    failure = devsteps.last_failure
    if failure:
        print("  Comando   : {}  (exit {})".format(failure.command, failure.exit_code))
        tail = [line for line in failure.output if line.strip()][-8:]
        if tail:
            print("  Salida    :")
            for line in tail:
                print("     | {}".format(line))
    hint = get_error_hint(msg + " " + (" ".join(failure.output) if failure else ""))
    if hint:
        print("  {} Sugerencia: {}".format(ui.get_icon("Hint"), hint))
    if devlog.log_file:
        print("  {} Log: {}".format(ui.get_icon("Log"), devlog.log_file))
    elif devlog.log_init_error:
        print("  {} Log: no se pudo crear - {}".format(ui.get_icon("Log"), devlog.log_init_error))
    print("  " + line)
    devlog.add_log_line("ERROR: {}".format(msg))


def main(argv: List[str]) -> int:
    raw_args = list(argv)
    json_mode = _test_raw_switch(raw_args, "Json")
    ui.initialize_ui(no_emoji=json_mode or _test_raw_switch(raw_args, "NoEmoji"))
    non_interactive = test_non_interactive_session(requested=json_mode or _test_raw_switch(raw_args, "NonInteractive"))
    result_file = _get_raw_value(raw_args, "ResultFile")
    runtime.quiet = _test_raw_switch(raw_args, "Quiet")
    runtime.non_interactive = non_interactive

    start = time.monotonic()
    exit_code = 0
    data: Any = None
    error_info: Optional[Dict[str, Any]] = None
    invocation: Optional[Invocation] = None
    show_frame = True
    help_only = False
    dry_run = False

    try:
        positional = [str(t) for t in raw_args if not is_option_token(t)]
        if (positional and positional[0] == "Help") or _test_raw_switch(raw_args, "Help"):
            help_only = True
            show_frame = False
            names = positional[1:] if positional and positional[0] == "Help" else positional
            devlog.initialize_log("dev-tool " + " ".join(raw_args))
            if json_mode or result_file:
                data = devhelp.get_catalog()
                if names:
                    data["commands"] = [c for c in data["commands"] if c["name"] == names[0]]
            else:
                devhelp.show_help(names[0] if names else None, names[1] if len(names) > 1 else None)
        else:
            invocation = resolve_invocation(raw_args, pipeline_input=[])
            dry_run = bool(invocation.globals.get("DryRun"))
            runtime.dry_run = dry_run
    except UsageError as exc:
        devlog.initialize_log("dev-tool " + " ".join(raw_args))
        exit_code = 2
        print("")
        print("{} dev-tool {}".format(ui.get_icon("Tool"), " ".join(raw_args)))
        _report_error(exc)
        error_info = {
            "kind": "usage", "code": None, "message": str(exc), "step": None, "hint": "dev-tool Help",
            "failedCommand": None, "failedExit": None, "failedOutput": None,
        }
        invocation = None

    if exit_code == 0 and invocation:
        invocation_text = _get_invocation_text(invocation, raw_args)
        devlog.initialize_log(invocation_text)
        if non_interactive:
            devlog.add_log_line("      (modo no interactivo)")
        is_menu_case = not invocation.command or not invocation.action
        if not is_menu_case or non_interactive:
            print("")
            print("{} {}".format(ui.get_icon("Tool"), invocation_text))
            if dry_run:
                ui.write_log("Modo DRY-RUN: no se modificara nada.", "Warn")
        else:
            show_frame = False

        current_step: Optional[str] = None
        try:
            config_defaults = {
                "ConfigPath": "settings.json", "DomainsPath": "domains.json", "ProfilesConfigPath": "profiles.json",
                "RedisConfigPath": "redis.json", "KafkaConfigPath": "kafka.json", "JiraConfigPath": "jira.json",
                "H2ConfigPath": "h2.json", "ConfluenceConfigPath": "confluence.json", "JarsConfigPath": "jars.json",
            }
            g = invocation.globals
            paths = {}
            for key, default_name in config_defaults.items():
                value = g.get(key)
                paths[key] = str(Path(value).resolve()) if value else str(_ROOT / "config" / default_name)

            config_obj: Dict[str, Any] = {}
            config_dir = str(Path(paths["ConfigPath"]).parent)
            try:
                config_obj = devconfig.read_json_file(paths["ConfigPath"])
            except Exception as exc:
                if invocation.command and invocation.command.needs_settings:
                    raise
                devlog.add_log_line("settings.json no disponible: {}".format(exc))

            # javaHome/javaVersions: igual que dev-tool.ps1 (JDK por defecto para Kafka/H2/Jars
            # cuando su propia config no define javaHome/javaVersion: la version activa de
            # settings.json, la default, o JAVA_HOME).
            from devtool.java.versions import get_tool_versions
            from devtool.java.select import select_tool_version

            java_versions = get_tool_versions(config_obj, config_dir, "java") if config_obj else []
            java_home = os.environ.get("JAVA_HOME")
            try:
                default_java = select_tool_version(config_obj, config_dir, "java", no_prompt=True, prefer_active=True)
                if default_java:
                    java_home = default_java.home
            except Exception:
                pass

            ctx = {
                "config": config_obj, "configDir": config_dir, "configPath": paths["ConfigPath"],
                "domainsPath": paths["DomainsPath"], "profilesConfigPath": paths["ProfilesConfigPath"],
                "redisConfigPath": paths["RedisConfigPath"], "kafkaConfigPath": paths["KafkaConfigPath"],
                "jiraConfigPath": paths["JiraConfigPath"], "h2ConfigPath": paths["H2ConfigPath"],
                "confluenceConfigPath": paths["ConfluenceConfigPath"], "jarsConfigPath": paths["JarsConfigPath"],
                "javaHome": java_home, "javaVersions": java_versions,
            }

            if not invocation.command:
                if non_interactive:
                    from devtool.core.registry import COMMANDS

                    names = ", ".join(sorted(COMMANDS.keys()))
                    raise UsageError("Indica un comando (dev-tool Help los lista): {}.".format(names))
                from devtool import menu

                menu.show_main_menu(ctx)
                devlog.add_log_line("===== fin: menu interactivo cerrado")
                return 0
            if not invocation.action:
                acts = ", ".join(a.name for a in invocation.command.actions if a.name)
                raise UsageError("'{}' necesita una accion: {}.".format(invocation.command_name, acts))

            action = invocation.action
            label = "{} {}".format(invocation.command_name, action.name) if action.name else invocation.command_name
            if action.steps:
                state: Dict[str, Any] = {}
                results = []
                for step in action.steps:
                    current_step = step["name"]
                    results.append(devsteps.invoke_step(step["name"], step["run"], (invocation.params, ctx, state)))
                data = _merge_step_data(results)
            else:
                current_step = label
                result = devsteps.invoke_step(label, action.run, (invocation.params, ctx))
                data = _merge_step_data([result])
            current_step = None
        except ErrorWithData as exc:
            exit_code = 1
            data = exc.data
            _report_error(exc, current_step)
            failure = devsteps.last_failure
            error_info = {
                "kind": "error", "code": None, "message": str(exc), "step": current_step,
                "hint": get_error_hint(str(exc) + " " + (" ".join(failure.output) if failure else "")),
                "failedCommand": failure.command if failure else None,
                "failedExit": failure.exit_code if failure else None,
                "failedOutput": [line for line in failure.output if line.strip()][-15:] if failure else None,
            }

            if action.display == "raw" and data is not None and not json_mode:
                items = data if isinstance(data, list) else [data]
                for item in items:
                    print(item if isinstance(item, str) else json.dumps(item, ensure_ascii=False, indent=2))

        except Exception as exc:  # noqa: BLE001 - se reclasifica abajo por tipo
            msg = str(exc)
            is_usage = isinstance(exc, UsageError) or bool(re.match(r"^Falta |no valida: ", msg))
            exit_code = 2 if is_usage else 1
            error_code = exc.code if isinstance(exc, DevToolError) else None
            _report_error(exc, current_step)
            failure = devsteps.last_failure
            error_info = {
                "kind": "usage" if is_usage else "error", "code": error_code, "message": msg, "step": current_step,
                "hint": get_error_hint(msg + " " + (" ".join(failure.output) if failure else "")),
                "failedCommand": failure.command if failure else None,
                "failedExit": failure.exit_code if failure else None,
                "failedOutput": [line for line in failure.output if line.strip()][-15:] if failure else None,
            }

    elapsed = time.monotonic() - start
    if show_frame:
        devsteps.write_step_summary()
        print("")
        if exit_code == 0:
            print("{} Terminado OK en {}".format(ui.get_icon("Party"), ui.format_duration(_as_timedelta(elapsed))))
        else:
            print("{} Terminado con errores (exit {}) en {}".format(ui.get_icon("Error"), exit_code, ui.format_duration(_as_timedelta(elapsed))))
    devlog.add_log_line("===== fin: {} exit {} ({})".format("OK" if exit_code == 0 else "ERROR", exit_code, ui.format_duration(_as_timedelta(elapsed))))

    if json_mode or result_file:
        command_text = _get_invocation_text(invocation, raw_args) if invocation else ("dev-tool " + " ".join(raw_args))
        result_obj = {
            "ok": exit_code == 0,
            "version": DEVTOOL_VERSION,
            "exitCode": exit_code,
            "command": command_text,
            "nonInteractive": non_interactive,
            "dryRun": dry_run,
            "durationMs": int(elapsed * 1000),
            "steps": [{"name": s.name, "status": s.status.lower(), "durationMs": int(s.elapsed * 1000)} for s in devsteps.STEPS],
            "data": data,
            "error": error_info,
            "log": str(devlog.log_file) if devlog.log_file else None,
            "logInitError": devlog.log_init_error,
        }
        result_json = json.dumps(result_obj, ensure_ascii=False, separators=(",", ":"))
        if result_file:
            try:
                Path(result_file).resolve().write_text(result_json, encoding="utf-8")
            except OSError as exc:
                ui.write_log("No se pudo escribir -ResultFile {}: {}".format(result_file, exc), "Warn")
        if json_mode:
            print(result_json)

    return exit_code


def _as_timedelta(seconds: float):
    from datetime import timedelta

    return timedelta(seconds=seconds)


def run() -> None:
    """Punto de entrada para el entry point `dev-tool` instalado por pip (ver pyproject.toml)."""
    sys.exit(main(sys.argv[1:]))


if __name__ == "__main__":
    run()
