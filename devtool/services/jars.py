"""Apps .jar propias configuradas en jars.json (p.ej. akhq.jar como cliente de Kafka).

Equivalente a lib/services/JarsConfig.ps1 y JarsServer.ps1.
"""

import os
import time
from dataclasses import dataclass, field
from typing import Dict, List, Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, read_json_file, resolve_config_path
from devtool.core.errors import UsageError
from devtool.java.versions import resolve_tool_java_home
from devtool.services.process import (
    get_managed_service_info,
    get_managed_service_state,
    get_service_log_tail,
    start_managed_service,
    stop_managed_service,
    test_tcp_port,
    wait_managed_service,
)


@dataclass
class JarApp:
    name: str
    jar: Optional[str]
    java_home: Optional[str]
    args: List[str]
    jar_args: List[str]
    env: Dict[str, str]
    working_directory: str
    port: int
    url: str
    window: str
    timeout_sec: int


@dataclass
class JarsConfig:
    config_dir: str
    apps: List[JarApp] = field(default_factory=list)


def get_jars_config(path: str, fallback_java_home: Optional[str] = None, java_versions=None) -> JarsConfig:
    json_obj = read_json_file(path)
    config_dir = os.path.dirname(os.path.abspath(path))
    apps = []
    for a in get_config_value(json_obj, "apps", []) or []:
        name = str(get_config_value(a, "name", "") or "")
        if not name:
            continue
        jar = resolve_config_path(get_config_value(a, "jar"), config_dir)
        port = int(get_config_value(a, "port", 0) or 0)
        url = str(get_config_value(a, "url", "") or "")
        if not url and port:
            url = "http://localhost:{}".format(port)
        env_raw = get_config_value(a, "env", None) or {}
        env_map = {k: os.path.expandvars(str(v)) for k, v in env_raw.items()}
        working_directory = get_config_value(a, "workingDirectory")
        apps.append(JarApp(
            name=name, jar=jar,
            java_home=resolve_tool_java_home(a, config_dir, fallback_java_home, java_versions or [], "jars.json ({})".format(name)),
            args=list(get_config_value(a, "args", []) or []), jar_args=list(get_config_value(a, "jarArgs", []) or []),
            env=env_map, working_directory=resolve_config_path(working_directory, config_dir) if working_directory else config_dir,
            port=port, url=url, window=get_config_value(a, "window", "auto"),
            timeout_sec=int(get_config_value(a, "startupTimeoutSeconds", 30)),
        ))
    return JarsConfig(config_dir=config_dir, apps=apps)


def get_jars_ctx_config(ctx) -> JarsConfig:
    return get_jars_config(ctx["jarsConfigPath"], ctx.get("javaHome"), ctx.get("javaVersions"))


def get_jar_app(cfg: JarsConfig, name: Optional[str] = None) -> JarApp:
    if not name:
        if len(cfg.apps) == 1:
            return cfg.apps[0]
        raise UsageError("Falta -Name <app>. Configuradas en jars.json: {}.".format(", ".join(a.name for a in cfg.apps)))
    for app in cfg.apps:
        if app.name == name:
            return app
    raise UsageError("No hay una app '{}' en jars.json. Disponibles: {}.".format(name, ", ".join(a.name for a in cfg.apps)))


def _get_jar_java_exe(app: JarApp) -> str:
    if app.java_home:
        exe = os.path.join(app.java_home, "bin", "java.exe")
        if os.path.isfile(exe):
            return exe
        raise Exception("JDK invalido para '{}': {}".format(app.name, app.java_home))
    import shutil

    found = shutil.which("java")
    if found:
        return found
    raise Exception("'{}' necesita Java: define java.versions en settings.json o javaVersion/javaHome en jars.json.".format(app.name))


def jar_service_name(name: str) -> str:
    return "jar-{}".format(name)


def start_jar_app(app: JarApp):
    svc = jar_service_name(app.name)
    ui.write_log("Levantando '{}'".format(app.name), "Step")
    state = get_managed_service_state(svc)
    if state and state.alive:
        ui.write_log("'{}' ya esta corriendo (PID {}).".format(app.name, state.pid), "Warn")
        return get_jar_status(app)
    if app.port and test_tcp_port("localhost", app.port):
        raise Exception("El puerto {} ya esta en uso. Revisalo con: dev-tool Port Who -Port {}".format(app.port, app.port))
    if not app.jar or not os.path.isfile(app.jar):
        raise Exception("No existe el jar de '{}': {}. Configura 'jar' en jars.json.".format(app.name, app.jar))
    java = _get_jar_java_exe(app)
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se levantaria '{}' con {}".format(app.name, app.jar))
        return None

    if app.working_directory:
        os.makedirs(app.working_directory, exist_ok=True)
    prev_env = {}
    for k, v in app.env.items():
        prev_env[k] = os.environ.get(k)
        os.environ[k] = v
    try:
        proc_args = list(app.args) + ["-jar", app.jar] + list(app.jar_args)
        proc = start_managed_service(svc, java, proc_args, working_directory=app.working_directory, window_mode=app.window, title=app.name)
    finally:
        for k, v in prev_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    if app.port:
        wait_managed_service(svc, proc, lambda: test_tcp_port("localhost", app.port), app.timeout_sec, app.name)
        ui.write_log("'{}' levantado en {}".format(app.name, app.url), "Ok")
    else:
        time.sleep(2)
        if proc.has_exited:
            tail = get_service_log_tail(svc, 40)
            if tail:
                from devtool.core import steps
                from devtool.core.process_run import LastFailure

                steps.last_failure = LastFailure(command="{} (proceso terminado)".format(app.name), exit_code=proc.exit_code or -1, output=tail)
            raise Exception("'{}' termino al arrancar (exit {}).".format(app.name, proc.exit_code))
        ui.write_log("'{}' levantado (PID {}); no tiene -Port configurado para confirmar que responde.".format(app.name, proc.pid), "Ok")
    return get_jar_status(app)


def stop_jar_app(app: JarApp) -> None:
    svc = jar_service_name(app.name)
    ui.write_log("Deteniendo '{}'".format(app.name), "Step")
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se detendria '{}'".format(app.name))
        return

    def fallback():
        ui.write_log("'{}' no esta corriendo (o no lo levanto dev-tool).".format(app.name), "Warn")

    stop_managed_service(svc, fallback=fallback)


def get_jar_status(app: JarApp) -> dict:
    svc = jar_service_name(app.name)
    state = get_managed_service_state(svc)
    alive = bool(state and state.alive)
    running = test_tcp_port("localhost", app.port) if app.port else alive
    return {
        "name": app.name, "jar": app.jar, "running": running, "port": app.port,
        "url": app.url if app.port else None, "service": get_managed_service_info(svc),
    }


def show_jar_status(cfg: JarsConfig, name: Optional[str] = None) -> List[dict]:
    apps = [get_jar_app(cfg, name)] if name else list(cfg.apps)
    if not apps:
        ui.write_log("No hay apps configuradas en jars.json.", "Warn")
        return []
    results = []
    for app in apps:
        s = get_jar_status(app)
        where = "arriba ({})".format(s["url"]) if s["running"] and s["url"] else ("arriba" if s["running"] else "abajo")
        ui.write_log("{}: {}".format(s["name"], where), "Ok" if s["running"] else "Warn")
        if s["service"]["managed"]:
            log_part = ", log: {}".format(s["service"]["log"]) if s["service"]["log"] else ""
            ui.write_log("  PID {} ({}){}".format(s["service"]["pid"], s["service"]["mode"], log_part))
        results.append(s)
    return results
