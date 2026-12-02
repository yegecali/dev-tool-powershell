"""Comando Jar. Equivalente a lib/services/JarsCommands.ps1."""

from devtool.services.jars import get_jar_app, get_jars_ctx_config, show_jar_status, start_jar_app, stop_jar_app, jar_service_name
from devtool.core.registry import Action, Command, Param, register_command
from devtool.services.process import show_managed_service_log


def _run_list(p, ctx):
    cfg = get_jars_ctx_config(ctx)
    return [{"name": a.name, "jar": a.jar, "port": a.port, "url": a.url} for a in cfg.apps]


register_command(
    Command(
        name="Jar", help="Apps .jar configuradas (jars.json): levantar, detener, estado y logs", group="Servicios",
        actions=[
            Action(name="List", help="Apps configuradas en jars.json", run=_run_list),
            Action(name="Start", help="Levanta una app (ventana nueva, o sin ventana segun jars.json/modo no interactivo)",
                   effect="window", params=[Param("Name", help="Nombre configurado en jars.json (si solo hay una app, no hace falta)")],
                   run=lambda p, ctx: start_jar_app(get_jar_app(get_jars_ctx_config(ctx), p.get("Name")))),
            Action(name="Stop", help="Detiene la app (el proceso que levanto dev-tool)", effect="write",
                   params=[Param("Name", help="Nombre configurado en jars.json (si solo hay una app, no hace falta)")],
                   run=lambda p, ctx: stop_jar_app(get_jar_app(get_jars_ctx_config(ctx), p.get("Name")))),
            Action(name="Status", help="Estado de una app, o de todas si no se indica -Name",
                   params=[Param("Name", help="Nombre configurado en jars.json; sin indicarlo, muestra todas")],
                   run=lambda p, ctx: show_jar_status(get_jars_ctx_config(ctx), p.get("Name"))),
            Action(name="Logs", help="Ultimas lineas del log (solo si corrio sin ventana: window hidden o modo no interactivo)",
                   params=[Param("Name", help="Nombre configurado en jars.json (si solo hay una app, no hace falta)"),
                           Param("Lines", type="int", default=60, help="Cantidad de lineas")],
                   run=lambda p, ctx: show_managed_service_log(
                       jar_service_name(get_jar_app(get_jars_ctx_config(ctx), p.get("Name")).name), p.get("Lines") or 60)),
        ],
    )
)
