"""Comando H2. Equivalente a lib/services/H2Commands.ps1."""

from devtool.services.h2 import (
    export_h2_database,
    get_h2_ctx_config,
    initialize_h2_database,
    install_h2_jar,
    invoke_h2_script,
    invoke_h2_sql,
    open_h2_console,
    open_h2_shell,
    show_h2_rows,
    show_h2_status,
    show_h2_table,
    show_h2_tables,
    start_h2_server,
    stop_h2_server,
)
from devtool.core.registry import Action, Command, Param, register_command
from devtool.services.process import show_managed_service_log


def _h2_db_param():
    return Param("Database", help='Base de h2.json (default: "default")')


register_command(
    Command(
        name="H2", help="Base de datos H2: servidor, consola web, consultas, scripts y exportacion", group="Servicios",
        actions=[
            Action(name="Download", help="Descarga el jar de H2 (version de h2.json) a ~\\.m2", effect="write",
                   run=lambda p, ctx: install_h2_jar(get_h2_ctx_config(ctx))),
            Action(name="Start", help="Levanta el servidor TCP + consola web y espera a que responda", effect="window",
                   run=lambda p, ctx: start_h2_server(get_h2_ctx_config(ctx))),
            Action(name="Stop", help="Detiene el servidor", effect="write", run=lambda p, ctx: stop_h2_server(get_h2_ctx_config(ctx))),
            Action(name="Status", help="Jar, Java, puertos y bases (tamano, URL JDBC)", run=lambda p, ctx: show_h2_status(get_h2_ctx_config(ctx))),
            Action(name="Logs", help="Ultimas lineas del log del servidor (modo oculto)",
                   params=[Param("Lines", type="int", default=60, help="Cantidad de lineas")],
                   run=lambda p, ctx: show_managed_service_log("h2", p.get("Lines") or 60)),
            Action(name="Console", help="Abre la consola web en el navegador", effect="window",
                   run=lambda p, ctx: open_h2_console(get_h2_ctx_config(ctx))),
            Action(name="Tables", help="Lista las tablas", params=[_h2_db_param()],
                   run=lambda p, ctx: show_h2_tables(get_h2_ctx_config(ctx), p.get("Database"))),
            Action(name="Describe", help="Columnas de una tabla",
                   params=[_h2_db_param(), Param("Table", required=True, help="TABLA o ESQUEMA.TABLA")],
                   run=lambda p, ctx: show_h2_table(get_h2_ctx_config(ctx), p.get("Database"), p.get("Table"))),
            Action(name="Select", help="Primeras filas de una tabla",
                   params=[_h2_db_param(), Param("Table", required=True, help="TABLA o ESQUEMA.TABLA"), Param("Limit", type="int", default=20, help="Cantidad de filas")],
                   run=lambda p, ctx: show_h2_rows(get_h2_ctx_config(ctx), p.get("Database"), p.get("Table"), p.get("Limit") or 20)),
            Action(name="Query", help="Ejecuta una sentencia SQL (data = filas o updateCount)", effect="write",
                   params=[_h2_db_param(), Param("Sql", required=True, help="Una sentencia SQL")],
                   run=lambda p, ctx: invoke_h2_sql(get_h2_ctx_config(ctx), p.get("Database"), p.get("Sql"))),
            Action(name="RunScript", help="Ejecuta un archivo .sql", effect="write",
                   params=[_h2_db_param(), Param("ScriptFile", required=True, help="Ruta del .sql")],
                   run=lambda p, ctx: invoke_h2_script(get_h2_ctx_config(ctx), p.get("Database"), p.get("ScriptFile"))),
            Action(name="Init", help="Ejecuta los initScripts de la base", effect="write", params=[_h2_db_param()],
                   run=lambda p, ctx: initialize_h2_database(get_h2_ctx_config(ctx), p.get("Database"))),
            Action(name="Export", help="Dump SQL de la base (default en <baseDir>\\backups)",
                   params=[_h2_db_param(), Param("ScriptFile", help="Archivo de salida")],
                   run=lambda p, ctx: export_h2_database(get_h2_ctx_config(ctx), p.get("Database"), p.get("ScriptFile"))),
            Action(name="Shell", help="Shell SQL interactivo", effect="interactive", params=[_h2_db_param()],
                   run=lambda p, ctx: open_h2_shell(get_h2_ctx_config(ctx), p.get("Database"))),
        ],
    )
)
