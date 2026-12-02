"""Servidor Redis local (redis-server.exe / Memurai) y comando Redis. Equivalente a lib/services/Redis.ps1."""

import os
from dataclasses import dataclass
from typing import Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, read_json_file, resolve_config_path
from devtool.core.interactive import assert_interactive
from devtool.core.process_run import format_command_line, run_native
from devtool.services.process import (
    get_managed_service_info,
    remove_managed_service_state,
    start_detached,
    start_managed_service,
    stop_managed_service,
    test_tcp_port,
    wait_managed_service,
)


@dataclass
class RedisConfig:
    home: str
    server_exe: str
    cli_exe: str
    config_file: Optional[str]
    host: str
    port: int
    password: str
    timeout_sec: int
    window: str


def get_redis_config(path: str) -> RedisConfig:
    json_obj = read_json_file(path)
    config_dir = os.path.dirname(os.path.abspath(path))
    home = resolve_config_path(get_config_value(json_obj, "home"), config_dir)
    if not home:
        raise Exception("redis.json: falta 'home' (carpeta del binario de Redis).")
    config_file = get_config_value(json_obj, "configFile")
    return RedisConfig(
        home=home,
        server_exe=resolve_config_path(get_config_value(json_obj, "serverExe", "redis-server.exe"), home),
        cli_exe=resolve_config_path(get_config_value(json_obj, "cliExe", "redis-cli.exe"), home),
        config_file=resolve_config_path(config_file, home) if config_file else None,
        host=get_config_value(json_obj, "host", "127.0.0.1"),
        port=int(get_config_value(json_obj, "port", 6379)),
        password=os.path.expandvars(get_config_value(json_obj, "password", "") or ""),
        timeout_sec=int(get_config_value(json_obj, "startupTimeoutSeconds", 10)),
        window=get_config_value(json_obj, "window", "auto"),
    )


def _assert_redis_file(path: str, what: str) -> None:
    if not os.path.isfile(path):
        raise Exception("No se encontro {} en {}. Revisa 'home' en redis.json.".format(what, path))


def _to_redis_path(cfg: RedisConfig, path: str) -> str:
    """Los builds de Redis para Windows compilados con Cygwin no entienden "C:\\...": la ruta va
    como /cygdrive/c/...
    """
    import re

    if not os.path.isfile(os.path.join(cfg.home, "cygwin1.dll")):
        return path
    m = re.match(r"^([A-Za-z]):\\(.*)$", path)
    if not m:
        return path
    return "/cygdrive/{}/{}".format(m.group(1).lower(), m.group(2).replace("\\", "/"))


def _redis_cli_args(cfg: RedisConfig):
    args = ["-h", cfg.host, "-p", str(cfg.port)]
    if cfg.password:
        args += ["-a", cfg.password, "--no-auth-warning"]
    return args


def start_redis_server(cfg: RedisConfig):
    ui.write_log("Levantando Redis en {}:{}".format(cfg.host, cfg.port), "Step")
    _assert_redis_file(cfg.server_exe, "redis-server")
    if test_tcp_port(cfg.host, cfg.port):
        ui.write_log("Ya hay algo escuchando en el puerto {}.".format(cfg.port), "Warn")
        return get_redis_status(cfg)

    server_args = []
    if cfg.config_file:
        if os.path.isfile(cfg.config_file):
            server_args.append(_to_redis_path(cfg, cfg.config_file))
        else:
            ui.write_log("No existe {}, se levanta sin archivo de config.".format(cfg.config_file), "Warn")
    server_args += ["--port", str(cfg.port)]
    if cfg.password:
        server_args += ["--requirepass", cfg.password]
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se levantaria {}".format(format_command_line(cfg.server_exe, server_args)))
        return None

    proc = start_managed_service("redis", cfg.server_exe, server_args, working_directory=cfg.home, window_mode=cfg.window, title="Redis")
    wait_managed_service("redis", proc, lambda: test_tcp_port(cfg.host, cfg.port), cfg.timeout_sec, "Redis")
    ui.write_log("Redis levantado ({}:{}).".format(cfg.host, cfg.port), "Ok")
    return get_redis_status(cfg)


def stop_redis_server(cfg: RedisConfig) -> None:
    ui.write_log("Deteniendo Redis", "Step")
    if not test_tcp_port(cfg.host, cfg.port):
        ui.write_log("Redis no esta corriendo.", "Warn")
        remove_managed_service_state("redis")
        return
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se enviaria SHUTDOWN a Redis")
        return
    if os.path.isfile(cfg.cli_exe):
        run_native(cfg.cli_exe, _redis_cli_args(cfg) + ["shutdown"], allow_failure=True)
    if test_tcp_port(cfg.host, cfg.port):
        stop_managed_service("redis")
    else:
        remove_managed_service_state("redis")
    if test_tcp_port(cfg.host, cfg.port):
        raise Exception("Redis sigue respondiendo despues de SHUTDOWN.")
    ui.write_log("Redis detenido.", "Ok")


def get_redis_status(cfg: RedisConfig) -> dict:
    up = test_tcp_port(cfg.host, cfg.port)
    ping = None
    if up and os.path.isfile(cfg.cli_exe):
        res = run_native(cfg.cli_exe, _redis_cli_args(cfg) + ["ping"], allow_failure=True, silent=True)
        ping = " ".join(res.output).strip()
    return {
        "running": up, "host": cfg.host, "port": cfg.port, "ping": ping,
        "binary": cfg.server_exe, "binaryExists": os.path.isfile(cfg.server_exe), "service": get_managed_service_info("redis"),
    }


def show_redis_status(cfg: RedisConfig) -> dict:
    ui.write_log("Estado de Redis ({}:{})".format(cfg.host, cfg.port), "Step")
    s = get_redis_status(cfg)
    ui.write_log("Binario: {} {}".format(cfg.server_exe, "(ok)" if s["binaryExists"] else "(NO EXISTE)"))
    if not s["running"]:
        ui.write_log("Redis no esta corriendo.", "Warn")
    elif s["ping"]:
        ui.write_log("PING -> {}".format(s["ping"]), "Ok")
    else:
        ui.write_log("Puerto abierto (redis-cli no encontrado para hacer PING).", "Ok")
    if s["service"]["managed"]:
        log_part = ", log: {}".format(s["service"]["log"]) if s["service"]["log"] else ""
        ui.write_log("Proceso registrado: PID {} ({}){}".format(s["service"]["pid"], s["service"]["mode"], log_part))
    return s


def open_redis_cli(cfg: RedisConfig) -> None:
    assert_interactive("redis-cli", "Para verificar Redis usa la accion Status.")
    _assert_redis_file(cfg.cli_exe, "redis-cli")
    start_detached(cfg.cli_exe, _redis_cli_args(cfg), cfg.home, "redis-cli")
    ui.write_log("redis-cli abierto en una ventana nueva.", "Ok")
