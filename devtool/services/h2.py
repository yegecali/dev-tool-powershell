"""Base de datos H2: config, servidor TCP + consola web, conexiones y consultas.

Equivalente a lib/services/H2Config.ps1, H2Server.ps1, H2Connection.ps1 y H2Data.ps1.
"""

import glob
import os
import re
import time
import urllib.request
from dataclasses import dataclass
from typing import List, Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, read_json_file, resolve_config_path
from devtool.core.errors import UsageError
from devtool.core.interactive import assert_interactive
from devtool.java.versions import resolve_tool_java_home
from devtool.core.process_run import run_native
from devtool.services.process import (
    get_managed_service_info,
    start_detached,
    start_managed_service,
    stop_managed_service,
    test_tcp_port,
    wait_managed_service,
)


@dataclass
class H2Database:
    name: str
    user: str
    password: str
    url_options: str
    init_scripts: List[str]


@dataclass
class H2Config:
    config_dir: str
    jar: Optional[str]
    version: str
    java_home: Optional[str]
    base_dir: str
    tcp_port: int
    web_port: int
    tcp_password: str
    allow_others: bool
    if_not_exists: bool
    timeout_sec: int
    default: str
    window: str
    databases: List[H2Database]


def get_h2_config(path: str, fallback_java_home: Optional[str] = None, java_versions=None) -> H2Config:
    json_obj = read_json_file(path)
    config_dir = os.path.dirname(os.path.abspath(path))
    databases = []
    for d in get_config_value(json_obj, "databases", []) or []:
        name = str(get_config_value(d, "name", "") or "")
        if not name:
            continue
        databases.append(H2Database(
            name=name, user=get_config_value(d, "user", "sa"),
            password=os.path.expandvars(str(get_config_value(d, "password", "") or "")),
            url_options=str(get_config_value(d, "urlOptions", "") or ""),
            init_scripts=[resolve_config_path(s, config_dir) for s in (get_config_value(d, "initScripts", []) or [])],
        ))
    if not databases:
        raise Exception("h2.json: define al menos una base en 'databases'.")

    return H2Config(
        config_dir=config_dir, jar=resolve_config_path(get_config_value(json_obj, "jar"), config_dir),
        version=get_config_value(json_obj, "version", "2.3.232"),
        java_home=resolve_tool_java_home(json_obj, config_dir, fallback_java_home, java_versions or [], "h2.json"),
        base_dir=resolve_config_path(get_config_value(json_obj, "baseDir", r"%USERPROFILE%\h2-data"), config_dir),
        tcp_port=int(get_config_value(json_obj, "tcpPort", 9192)), web_port=int(get_config_value(json_obj, "webPort", 8082)),
        tcp_password=get_config_value(json_obj, "tcpPassword", "h2-shutdown"),
        allow_others=bool(get_config_value(json_obj, "allowOthers", False)),
        if_not_exists=bool(get_config_value(json_obj, "ifNotExists", True)),
        timeout_sec=int(get_config_value(json_obj, "startupTimeoutSeconds", 20)),
        default=get_config_value(json_obj, "default", databases[0].name),
        window=get_config_value(json_obj, "window", "auto"), databases=databases,
    )


def get_h2_ctx_config(ctx) -> H2Config:
    return get_h2_config(ctx["h2ConfigPath"], ctx.get("javaHome"), ctx.get("javaVersions"))


def _h2_maven_dir() -> str:
    return os.path.join(os.environ.get("USERPROFILE", os.path.expanduser("~")), ".m2", "repository", "com", "h2database", "h2")


def find_h2_jar(cfg: H2Config) -> str:
    candidates = []
    if cfg.jar:
        if os.path.isfile(cfg.jar):
            return cfg.jar
        if os.path.isdir(cfg.jar):
            candidates += glob.glob(os.path.join(cfg.jar, "**", "h2*.jar"), recursive=True)
    maven_dir = _h2_maven_dir()
    if os.path.isdir(maven_dir):
        candidates += glob.glob(os.path.join(maven_dir, "**", "h2-*.jar"), recursive=True)

    def version_key(path):
        m = re.match(r"^h2-(\d+(\.\d+)*)\.jar$", os.path.basename(path))
        if not m:
            return None
        return tuple(int(p) for p in m.group(1).split("."))

    versioned = [(version_key(c), c) for c in candidates if version_key(c)]
    if versioned:
        return max(versioned, key=lambda t: t[0])[1]
    raise Exception("No se encontro el jar de H2. Configura 'jar' en h2.json o ejecuta la accion Download.")


def install_h2_jar(cfg: H2Config) -> None:
    v = cfg.version
    target = os.path.join(_h2_maven_dir(), v, "h2-{}.jar".format(v))
    ui.write_log("Descargando H2 {}".format(v), "Step")
    if os.path.isfile(target):
        ui.write_log("Ya existe {}".format(target), "Ok")
        return
    url = "https://repo1.maven.org/maven2/com/h2database/h2/{0}/h2-{0}.jar".format(v)
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] {} -> {}".format(url, target))
        return
    os.makedirs(os.path.dirname(target), exist_ok=True)
    try:
        urllib.request.urlretrieve(url, target)
    except Exception as exc:
        try:
            os.remove(target)
        except OSError:
            pass
        raise Exception("No se pudo descargar {} : {}".format(url, exc))
    ui.write_log("H2 descargado en {}".format(target), "Ok")


def _get_h2_java_exe(cfg: H2Config) -> str:
    if cfg.java_home:
        exe = os.path.join(cfg.java_home, "bin", "java.exe")
        if os.path.isfile(exe):
            return exe
        raise Exception("JDK invalido para H2: {}".format(cfg.java_home))
    import shutil

    found = shutil.which("java")
    if found:
        return found
    raise Exception("H2 necesita Java: define java.versions en settings.json o javaVersion en h2.json.")


def get_h2_database(cfg: H2Config, name: Optional[str] = None) -> H2Database:
    name = name or cfg.default
    for db in cfg.databases:
        if db.name == name:
            return db
    raise Exception("No hay una base '{}' en h2.json. Disponibles: {}".format(name, ", ".join(d.name for d in cfg.databases)))


def test_h2_server(cfg: H2Config) -> bool:
    return test_tcp_port("localhost", cfg.tcp_port)


def get_h2_url(cfg: H2Config, db: H2Database, tcp: bool = False) -> str:
    if tcp or test_h2_server(cfg):
        return "jdbc:h2:tcp://localhost:{}/{}{}".format(cfg.tcp_port, db.name, db.url_options)
    file_path = os.path.join(cfg.base_dir, db.name).replace("\\", "/")
    return "jdbc:h2:file:{}{}".format(file_path, db.url_options)


def _get_h2_connection_args(cfg: H2Config, db: H2Database, command_line: bool = False) -> List[str]:
    password = db.password if db.password else ('""' if command_line else "")
    return ["-url", get_h2_url(cfg, db), "-user", db.user, "-password", password]


def invoke_h2_tool(cfg: H2Config, cls: str, arguments: List[str]) -> List[str]:
    java = _get_h2_java_exe(cfg)
    jar = find_h2_jar(cfg)
    res = run_native(java, ["-cp", jar, cls] + arguments)
    errors = [l for l in res.output if re.match(r"^(Error: |Exception in thread|org\.h2\.jdbc\.\w+Exception)", l)]
    if res.exit_code != 0 or errors:
        msg = " ".join(errors) if errors else " ".join(res.output)
        msg = re.sub(r"\s*\[\d+-\d+\]$", "", msg)
        raise Exception("H2: {}".format(msg))
    return res.output


def _write_h2_console_settings(cfg: H2Config) -> None:
    lines = ["webAllowOthers={}".format(str(cfg.allow_others).lower()), "webPort={}".format(cfg.web_port), "webSSL=false"]
    for i, db in enumerate(cfg.databases):
        url = get_h2_url(cfg, db, tcp=True).replace(":", "\\:").replace("=", "\\=")
        lines.append("{}=H2 {}|org.h2.Driver|{}|{}".format(i, db.name, url, db.user))
    with open(os.path.join(cfg.base_dir, ".h2.server.properties"), "w", encoding="ascii", errors="replace") as fh:
        fh.write("\n".join(lines) + "\n")


def start_h2_server(cfg: H2Config):
    ui.write_log("Levantando H2 (tcp {}, web {})".format(cfg.tcp_port, cfg.web_port), "Step")
    if test_h2_server(cfg):
        ui.write_log("H2 ya esta corriendo en el puerto {}.".format(cfg.tcp_port), "Warn")
        return get_h2_status(cfg)
    if test_tcp_port("localhost", cfg.web_port):
        raise Exception("El puerto web {} ya esta en uso. Cambia webPort en h2.json.".format(cfg.web_port))
    java = _get_h2_java_exe(cfg)
    jar = find_h2_jar(cfg)
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se levantaria H2 con {}".format(jar))
        return None

    os.makedirs(cfg.base_dir, exist_ok=True)
    _write_h2_console_settings(cfg)
    server_args = [
        "-cp", jar, "org.h2.tools.Server",
        "-tcp", "-tcpPort", str(cfg.tcp_port), "-tcpPassword", cfg.tcp_password,
        "-web", "-webPort", str(cfg.web_port),
        "-baseDir", cfg.base_dir, "-properties", cfg.base_dir,
    ]
    if cfg.allow_others:
        server_args += ["-tcpAllowOthers", "-webAllowOthers"]
    if cfg.if_not_exists:
        server_args.append("-ifNotExists")

    proc = start_managed_service("h2", java, server_args, working_directory=cfg.base_dir, window_mode=cfg.window, title="H2")
    wait_managed_service("h2", proc, lambda: test_h2_server(cfg), cfg.timeout_sec, "H2")
    ui.write_log("H2 levantado. Datos en {}".format(cfg.base_dir), "Ok")
    for db in cfg.databases:
        ui.write_log("{:<12} {}  (user {})".format(db.name, get_h2_url(cfg, db, tcp=True), db.user))
    ui.write_log("Consola web: http://localhost:{}".format(cfg.web_port))
    return get_h2_status(cfg)


def stop_h2_server(cfg: H2Config) -> None:
    ui.write_log("Deteniendo H2", "Step")
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se detendria H2")
        return
    if test_h2_server(cfg):
        try:
            invoke_h2_tool(cfg, "org.h2.tools.Server", ["-tcpShutdown", "tcp://localhost:{}".format(cfg.tcp_port), "-tcpPassword", cfg.tcp_password])
        except Exception as exc:
            ui.write_log("tcpShutdown: {}".format(exc), "Warn")

    def fallback():
        if not test_h2_server(cfg):
            ui.write_log("H2 no esta corriendo.", "Warn")

    stop_managed_service("h2", fallback=fallback)


def get_h2_status(cfg: H2Config) -> dict:
    try:
        jar = find_h2_jar(cfg)
    except Exception:
        jar = None
    try:
        java = _get_h2_java_exe(cfg)
    except Exception:
        java = None
    databases = []
    for db in cfg.databases:
        file_path = os.path.join(cfg.base_dir, db.name + ".mv.db")
        exists = os.path.isfile(file_path)
        databases.append({
            "name": db.name, "default": db.name == cfg.default, "url": get_h2_url(cfg, db, tcp=True), "user": db.user,
            "exists": exists, "sizeBytes": os.path.getsize(file_path) if exists else 0,
        })
    return {
        "running": test_h2_server(cfg), "tcpPort": cfg.tcp_port, "webRunning": test_tcp_port("localhost", cfg.web_port),
        "consoleUrl": "http://localhost:{}".format(cfg.web_port), "jar": jar, "java": java, "baseDir": cfg.base_dir,
        "databases": databases, "service": get_managed_service_info("h2"),
    }


def show_h2_status(cfg: H2Config) -> dict:
    ui.write_log("Estado de H2", "Step")
    s = get_h2_status(cfg)
    if s["jar"]:
        ui.write_log("Jar: {}".format(s["jar"]), "Ok")
    else:
        ui.write_log("No se encontro el jar de H2 (dev-tool H2 Download).", "Warn")
    ui.write_log("Java: {}".format(s["java"] or "(no encontrado)"))
    ui.write_log("Servidor TCP :{} -> {}".format(cfg.tcp_port, "arriba" if s["running"] else "abajo"), "Ok" if s["running"] else "Warn")
    ui.write_log("Consola web  :{} -> {}".format(cfg.web_port, "arriba ({})".format(s["consoleUrl"]) if s["webRunning"] else "abajo"),
                 "Ok" if s["webRunning"] else "Warn")
    if s["service"]["managed"]:
        log_part = ", log: {}".format(s["service"]["log"]) if s["service"]["log"] else ""
        ui.write_log("Proceso registrado: PID {} ({}){}".format(s["service"]["pid"], s["service"]["mode"], log_part))
    ui.write_log("Bases en {}".format(cfg.base_dir), "Step")
    for db in s["databases"]:
        size = "{:.1f} MB".format(db["sizeBytes"] / 1048576) if db["exists"] else "(aun no creada)"
        ui.write_log("{:<12} {:<16} {}{}".format(db["name"], size, db["url"], " (default)" if db["default"] else ""))
    return s


def open_h2_console(cfg: H2Config) -> None:
    if not test_tcp_port("localhost", cfg.web_port):
        raise UsageError("La consola web no esta levantada. Usa la accion Start.")
    import webbrowser

    webbrowser.open("http://localhost:{}".format(cfg.web_port))
    ui.write_log("Consola abierta en el navegador. Elige la conexion guardada 'H2 <base>' en el desplegable.", "Ok")


def open_h2_shell(cfg: H2Config, database: Optional[str] = None) -> None:
    assert_interactive("El shell SQL de H2", 'Usa la accion Query -Sql "..." o RunScript -ScriptFile <archivo>.')
    db = get_h2_database(cfg, database)
    shell_args = ["-cp", find_h2_jar(cfg), "org.h2.tools.Shell"] + _get_h2_connection_args(cfg, db, command_line=True)
    start_detached(_get_h2_java_exe(cfg), shell_args, cfg.base_dir, "H2 Shell")
    ui.write_log("Shell SQL de '{}' abierto en otra ventana (escribe 'exit' para salir).".format(db.name), "Ok")


# ---- Datos: consultas, tablas, scripts ----

def _parse_h2_shell_output(lines: List[str]):
    lines = [l for l in lines if l is not None]
    for l in lines:
        m = re.match(r"^\(Update count: (\d+)", l)
        if m:
            return {"updateCount": int(m.group(1))}
    end = next((i for i, l in enumerate(lines) if re.match(r"^\(\d+ rows?, ", l)), -1)
    if end < 1:
        return []
    split = lambda l: [c.strip() for c in l.split(" | ")]
    header = split(lines[0])
    rows = []
    for i in range(1, end):
        cells = split(lines[i])
        row = {}
        for c, name in enumerate(header):
            v = cells[c] if c < len(cells) else None
            row[name] = None if v == "null" else v
        rows.append(row)
    return rows


def invoke_h2_sql(cfg: H2Config, database: Optional[str], sql: str):
    if not sql:
        raise Exception("Falta la consulta (-Sql).")
    db = get_h2_database(cfg, database)
    ui.write_log("[{}] {}".format(db.name, sql), "Step")
    # "WITH" no es por si solo de solo-lectura: "WITH x AS (...) INSERT/UPDATE/DELETE ..." modifica
    # datos, asi que no basta con mirar la primera palabra para esa forma.
    is_write_with = re.match(r"^\s*WITH\b", sql, re.IGNORECASE) and re.search(r"\b(INSERT|UPDATE|DELETE|MERGE)\b", sql, re.IGNORECASE)
    if runtime.dry_run and (is_write_with or not re.match(r"^\s*(SELECT|SHOW|EXPLAIN|WITH)\b", sql, re.IGNORECASE)):
        ui.write_log("[DRY-RUN] La sentencia modifica datos: no se ejecuta.")
        return None
    out = invoke_h2_tool(cfg, "org.h2.tools.Shell", _get_h2_connection_args(cfg, db) + ["-sql", sql])
    for line in out:
        print(line)
    return _parse_h2_shell_output(out)


def _assert_sql_identifier(name: str) -> None:
    if not re.match(r"^[A-Za-z_][\w$]*(\.[A-Za-z_][\w$]*)?$", name or ""):
        raise UsageError("Nombre de tabla invalido: '{}' (usa TABLA o ESQUEMA.TABLA).".format(name))


def show_h2_tables(cfg: H2Config, database: Optional[str] = None):
    return invoke_h2_sql(cfg, database, "SELECT TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE FROM INFORMATION_SCHEMA.TABLES "
                                         "WHERE TABLE_SCHEMA <> 'INFORMATION_SCHEMA' ORDER BY TABLE_SCHEMA, TABLE_NAME")


def show_h2_table(cfg: H2Config, database: Optional[str], table: str):
    if not table:
        raise Exception("Falta la tabla (-Table).")
    _assert_sql_identifier(table)
    parts = table.split(".")
    where = "UPPER(TABLE_NAME) = UPPER('{}')".format(parts[-1])
    if len(parts) == 2:
        where += " AND UPPER(TABLE_SCHEMA) = UPPER('{}')".format(parts[0])
    return invoke_h2_sql(cfg, database, "SELECT COLUMN_NAME, DATA_TYPE, CHARACTER_MAXIMUM_LENGTH AS LONGITUD, IS_NULLABLE, COLUMN_DEFAULT "
                                         "FROM INFORMATION_SCHEMA.COLUMNS WHERE {} ORDER BY ORDINAL_POSITION".format(where))


def show_h2_rows(cfg: H2Config, database: Optional[str], table: str, limit: int = 20):
    if not table:
        raise Exception("Falta la tabla (-Table).")
    _assert_sql_identifier(table)
    if limit <= 0:
        limit = 20
    return invoke_h2_sql(cfg, database, "SELECT * FROM {} LIMIT {}".format(table, limit))


def invoke_h2_script(cfg: H2Config, database: Optional[str], script_file: str) -> dict:
    if not script_file or not os.path.isfile(script_file):
        raise Exception("No existe el script SQL: {}".format(script_file))
    db = get_h2_database(cfg, database)
    file_path = os.path.abspath(script_file)
    ui.write_log("[{}] Ejecutando {}".format(db.name, file_path), "Step")
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] no se ejecuta")
        return None
    out = invoke_h2_tool(cfg, "org.h2.tools.RunScript", _get_h2_connection_args(cfg, db) + ["-script", file_path, "-showResults"])
    for line in out[-30:]:
        print(line)
    ui.write_log("Script ejecutado.", "Ok")
    return {"database": db.name, "script": file_path}


def initialize_h2_database(cfg: H2Config, database: Optional[str] = None):
    db = get_h2_database(cfg, database)
    if not db.init_scripts:
        ui.write_log("La base '{}' no tiene initScripts en h2.json.".format(db.name), "Warn")
        return []
    return [invoke_h2_script(cfg, db.name, s) for s in db.init_scripts]


def export_h2_database(cfg: H2Config, database: Optional[str] = None, script_file: Optional[str] = None) -> dict:
    db = get_h2_database(cfg, database)
    if not script_file:
        directory = os.path.join(cfg.base_dir, "backups")
        os.makedirs(directory, exist_ok=True)
        script_file = os.path.join(directory, "{}-{}.sql".format(db.name, time.strftime("%Y%m%d-%H%M%S")))
    ui.write_log("[{}] Exportando a {}".format(db.name, script_file), "Step")
    invoke_h2_tool(cfg, "org.h2.tools.Script", _get_h2_connection_args(cfg, db) + ["-script", script_file])
    ui.write_log("Exportado (se restaura con: H2 RunScript -Database {} -ScriptFile <archivo>).".format(db.name), "Ok")
    return {"database": db.name, "file": script_file}
