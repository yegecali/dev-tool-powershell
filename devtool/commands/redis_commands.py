"""Comando Redis. Equivalente a lib/services/Redis.ps1 (registro)."""

from devtool.services.redis import get_redis_config, open_redis_cli, show_redis_status, start_redis_server, stop_redis_server
from devtool.core.registry import Action, Command, Param, register_command
from devtool.services.process import show_managed_service_log


def _cfg(ctx):
    return get_redis_config(ctx["redisConfigPath"])


register_command(
    Command(
        name="Redis", help="Servidor Redis local (redis-server / Memurai)", group="Servicios",
        actions=[
            Action(name="Start", help="Levanta redis-server (oculto o en ventana segun 'window') y espera a que responda",
                   effect="window", run=lambda p, ctx: start_redis_server(_cfg(ctx))),
            Action(name="Stop", help="Detiene Redis (SHUTDOWN, o el proceso registrado)", effect="write",
                   run=lambda p, ctx: stop_redis_server(_cfg(ctx))),
            Action(name="Status", help="Estado: puerto, PING y proceso registrado", run=lambda p, ctx: show_redis_status(_cfg(ctx))),
            Action(name="Logs", help="Ultimas lineas del log (solo si se levanto en modo oculto)",
                   params=[Param("Lines", type="int", default=60, help="Cantidad de lineas")],
                   run=lambda p, ctx: show_managed_service_log("redis", p.get("Lines") or 60)),
            Action(name="Cli", help="Abre redis-cli (interactivo)", effect="interactive", run=lambda p, ctx: open_redis_cli(_cfg(ctx))),
        ],
    )
)
