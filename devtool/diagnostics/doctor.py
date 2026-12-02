"""Doctor: chequeo general del entorno con sugerencias. Equivalente a lib/diagnostics/Doctor.ps1 +
DoctorEnvChecks.ps1 + DoctorServiceChecks.ps1.
"""

import os
import re
import shutil
from pathlib import Path
from typing import Any, Dict, List, Optional

from devtool.core import ui
from devtool.core.config import get_config_value
from devtool.core.errors import ErrorWithData
from devtool.java.env import get_env_registry_value

_ROOT = Path(__file__).resolve().parent.parent.parent


def _check(area: str, name: str, status: str, detail: str, fix: str = "") -> Dict[str, str]:
    return {"area": area, "name": name, "status": status, "detail": detail, "fix": fix}


def _future_path_entries() -> List[str]:
    """PATH que vera una terminal nueva: Machine + User, con %VAR% resuelto contra el registro."""
    user_vars: Dict[str, str] = {}
    for scope in ("Machine", "User"):
        try:
            import winreg

            hive, path = (winreg.HKEY_LOCAL_MACHINE, r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment") if scope == "Machine" else (winreg.HKEY_CURRENT_USER, "Environment")
            with winreg.OpenKey(hive, path) as key:
                i = 0
                while True:
                    try:
                        n, v, _ = winreg.EnumValue(key, i)
                    except OSError:
                        break
                    user_vars[n] = v
                    i += 1
        except Exception:
            continue

    def expand(value: str) -> str:
        def repl(m: "re.Match[str]") -> str:
            n = m.group(1)
            if n in user_vars and n.lower() != "path":
                return user_vars[n]
            return os.environ.get(n, m.group(0))

        return re.sub(r"%([^%]+)%", repl, value)

    machine = user_vars.get("Path", "") if "Path" in user_vars else ""
    raw = "{};{}".format(get_env_registry_value("Path", "Machine") or "", get_env_registry_value("Path", "User") or "")
    return [expand(p).strip().rstrip("\\") for p in raw.split(";") if p.strip()]


def _find_in_future_path(entries: List[str], exe: str) -> Optional[str]:
    for e in entries:
        candidate = os.path.join(e, exe)
        if os.path.isfile(candidate):
            return candidate
    return None


def _shell_checks(future: List[str]) -> List[Dict[str, str]]:
    import platform

    checks = [_check("dev-tool", "Python", "info", "Python {}".format(platform.python_version()))]
    root = str(_ROOT).rstrip("\\")
    if any(e.rstrip("\\").lower() == root.lower() for e in future):
        checks.append(_check("dev-tool", "dev-tool en el PATH", "ok", str(_ROOT)))
    else:
        checks.append(_check("dev-tool", "dev-tool en el PATH", "warn", "No esta en el PATH: hay que invocarlo con la ruta completa", "dev-tool Install"))
    return checks


def _config_checks(ctx: Dict[str, Any]) -> List[Dict[str, str]]:
    from devtool.commands.config_commands import _config_file_map, _test_config_file

    checks = []
    for name, info in _config_file_map(ctx).items():
        r = _test_config_file(name, info["file"], info["schema"])
        first = " | ".join("{}: {}".format(i["path"], i["message"]) for i in r["issues"][:2])
        if r["status"] == "ok":
            checks.append(_check("Configuracion", "{}.json".format(name), "ok", r["file"]))
        elif r["status"] == "missing":
            if name == "settings":
                checks.append(_check("Configuracion", "{}.json".format(name), "error", "No existe ({})".format(r["file"]), "Crear config\\settings.json (ver README)"))
            else:
                checks.append(_check("Configuracion", "{}.json".format(name), "info", "No existe ({})".format(r["file"])))
        elif r["status"] == "warning":
            checks.append(_check("Configuracion", "{}.json".format(name), "warn", first, "dev-tool Config Validate"))
        else:
            checks.append(_check("Configuracion", "{}.json".format(name), "error", first, "dev-tool Config Validate"))
    return checks


def _java_checks(ctx: Dict[str, Any], future: List[str], scope: str) -> List[Dict[str, str]]:
    from devtool.java.versions import get_tool_versions

    java_home = get_env_registry_value("JAVA_HOME", scope)
    if not java_home:
        return [_check("Java", "JAVA_HOME", "warn", "No definida", "dev-tool Env -JavaVersion <v>")]
    if not os.path.isfile(os.path.join(java_home, "bin", "java.exe")):
        return [_check("Java", "JAVA_HOME", "error", "{} no tiene bin\\java.exe".format(java_home), "dev-tool Env -JavaVersion <v>")]

    checks = []
    known = [v for v in get_tool_versions(ctx["config"], ctx["configDir"], "java") if v.home.rstrip("\\").lower() == java_home.rstrip("\\").lower()]
    if known:
        checks.append(_check("Java", "JAVA_HOME", "ok", "{} (version '{}')".format(java_home, known[0].name)))
    else:
        checks.append(_check("Java", "JAVA_HOME", "warn", "{} (no esta en settings.json)".format(java_home), "Agregarlo a java.versions (dev-tool Versions)"))

    java_exe = _find_in_future_path(future, "java.exe")
    expected = os.path.join(java_home, "bin", "java.exe")
    if not java_exe:
        checks.append(_check("Java", "java en el PATH", "warn", "java.exe no aparece en el PATH", "dev-tool Env (agrega %JAVA_HOME%\\bin)"))
    elif java_exe.lower() == expected.lower():
        checks.append(_check("Java", "java en el PATH", "ok", java_exe))
    else:
        checks.append(_check("Java", "java en el PATH", "warn", "Una terminal nueva usara {} (va antes en el PATH de maquina)".format(java_exe), "Quitar esa entrada del PATH de sistema (requiere admin) o anteponer %JAVA_HOME%\\bin"))
    return checks


def _truststore_checks(ctx: Dict[str, Any], scope: str) -> List[Dict[str, str]]:
    from devtool.java.truststore import get_user_truststore_path

    var = get_config_value(ctx["config"], "certificates.truststoreEnvVar", "JAVA_TOOL_OPTIONS")
    options = get_env_registry_value(var, scope) or ""
    m = re.search(r'javax\.net\.ssl\.trustStore=("?)([^"\s]+)\1', options)
    if not m:
        return []
    store = m.group(2)
    java_home = get_env_registry_value("JAVA_HOME", scope)
    expected = get_user_truststore_path(java_home) if java_home else None
    if not os.path.exists(store):
        return [_check("Java", "Truststore de usuario", "error", "No existe {}".format(store), "dev-tool Certs -JavaVersion <v>")]
    if expected and store != expected:
        return [_check("Java", "Truststore de usuario", "warn", "Apunta a {}, que no es el del JDK activo".format(store), "dev-tool Env -JavaVersion <v> (lo reajusta)")]
    return [_check("Java", "Truststore de usuario", "ok", store)]


def _maven_checks(ctx: Dict[str, Any], future: List[str], scope: str) -> List[Dict[str, str]]:
    checks = []
    m2 = get_env_registry_value("M2_HOME", scope)
    if not m2:
        checks.append(_check("Maven", "M2_HOME", "warn", "No definida", "dev-tool Env -MavenVersion <v>"))
    elif not os.path.isfile(os.path.join(m2, "bin", "mvn.cmd")):
        checks.append(_check("Maven", "M2_HOME", "error", "{} no tiene bin\\mvn.cmd".format(m2), "dev-tool Env -MavenVersion <v>"))
    else:
        checks.append(_check("Maven", "M2_HOME", "ok", m2))
        mvn = _find_in_future_path(future, "mvn.cmd")
        expected = os.path.join(m2, "bin", "mvn.cmd")
        if not mvn:
            checks.append(_check("Maven", "mvn en el PATH", "warn", "mvn.cmd no aparece en el PATH", "dev-tool Env"))
        elif mvn.lower() != expected.lower():
            checks.append(_check("Maven", "mvn en el PATH", "warn", "Una terminal nueva usara {}".format(mvn), "Revisar el PATH"))
        else:
            checks.append(_check("Maven", "mvn en el PATH", "ok", mvn))
    checks.append(_settings_xml_check(ctx))
    return checks


def _settings_xml_check(ctx: Dict[str, Any]) -> Dict[str, str]:
    from devtool.java.maven_settings import assert_m2_settings_xml, get_m2_active_profile, get_m2_settings_config

    try:
        cfg = get_m2_settings_config(ctx["config"], ctx["configDir"])
    except Exception as exc:
        return _check("Maven", "settings.xml", "warn", str(exc))
    if not os.path.exists(cfg.target):
        return _check("Maven", "settings.xml", "info", "No existe {} (Maven usa valores por defecto)".format(cfg.target))
    try:
        assert_m2_settings_xml(cfg.target)
    except Exception as exc:
        return _check("Maven", "settings.xml", "error", str(exc), "dev-tool M2Settings Restore -Backup last")
    active = get_m2_active_profile(cfg)
    if active:
        return _check("Maven", "settings.xml", "ok", "{} (perfil '{}')".format(cfg.target, active.name))
    return _check("Maven", "settings.xml", "ok", "{} (sin perfil)".format(cfg.target), "dev-tool M2Settings Save -Profile <empresa>")


def _profile_checks() -> List[Dict[str, str]]:
    from devtool.java.profiles import get_devtool_state

    state = get_devtool_state()
    active = state.get("activeProfile")
    detail = "{} (desde {})".format(active, state.get("appliedAt")) if active else "Ninguno"
    return [_check("Perfiles", "Perfil activo", "info", detail)]


def _service_checks(ctx: Dict[str, Any]) -> List[Dict[str, str]]:
    from devtool.services.h2 import get_h2_ctx_config
    from devtool.services.kafka import get_kafka_ctx_config
    from devtool.services.redis import get_redis_config
    from devtool.services.process import get_managed_service_state

    checks = []
    ports: Dict[str, int] = {}
    try:
        k = get_kafka_ctx_config(ctx)
        ports["Kafka {}".format(k.broker_port)] = k.broker_port
    except Exception:
        pass
    try:
        h = get_h2_ctx_config(ctx)
        ports["H2 tcp {}".format(h.tcp_port)] = h.tcp_port
        ports["H2 web {}".format(h.web_port)] = h.web_port
    except Exception:
        pass
    try:
        r = get_redis_config(ctx["redisConfigPath"])
        ports["Redis {}".format(r.port)] = r.port
    except Exception:
        pass

    by_value: Dict[int, List[str]] = {}
    for label, value in ports.items():
        by_value.setdefault(value, []).append(label)
    for value, labels in by_value.items():
        if len(labels) > 1:
            checks.append(_check("Servicios", "Puerto {}".format(value), "error", "Configurado para: {}".format(", ".join(labels)), "Cambiar uno de los puertos en kafka.json / h2.json / redis.json"))

    command_names = {"kafka": "Kafka", "kafka-zookeeper": "Kafka", "h2": "H2", "redis": "Redis"}
    for svc, cmd_name in command_names.items():
        s = get_managed_service_state(svc)
        if not s:
            continue
        if s.alive:
            checks.append(_check("Servicios", svc, "info", "Corriendo (PID {}, {})".format(s.pid, s.mode)))
        else:
            checks.append(_check("Servicios", svc, "info", "Registro de un proceso que ya no corre (PID {})".format(s.pid), "dev-tool {} Stop (limpia el registro)".format(cmd_name)))
    return checks


def _atlassian_checks(ctx: Dict[str, Any], online: bool) -> List[Dict[str, str]]:
    from devtool.atlassian.cookie import get_atlassian_cookie_status

    checks = []
    for product, path_key in (("Jira", "jiraConfigPath"), ("Confluence", "confluenceConfigPath")):
        path = ctx.get(path_key)
        if not path or not os.path.exists(path):
            continue
        name = "{} cookie".format(product)
        fix = "dev-tool {} SetCookie -FromClipboard".format(product)
        cs = get_atlassian_cookie_status(path, product)
        status = cs["status"]
        if status == "ok":
            checks.append(_check("Atlassian", name, "ok", cs["detail"]))
        elif status == "unknown":
            checks.append(_check("Atlassian", name, "ok", "{} (usa -Online para verificar la sesion)".format(cs["detail"])))
        elif status == "expiring":
            checks.append(_check("Atlassian", name, "warn", cs["detail"], fix))
        elif status == "expired":
            checks.append(_check("Atlassian", name, "error", "Desactualizada: {}".format(cs["detail"]), fix))
        elif status == "missing":
            checks.append(_check("Atlassian", name, "warn", cs["detail"], fix))
        else:
            checks.append(_check("Atlassian", name, "warn", cs["detail"]))

        if not online or status not in ("ok", "unknown", "expiring"):
            continue
        try:
            from devtool.atlassian.http import call_atlassian_api, get_jira_config

            cfg = get_jira_config(path, product)
            api_path = "/rest/api/3/myself" if product == "Jira" else "/wiki/rest/api/user/current"
            me = call_atlassian_api(cfg, api_path)
            checks.append(_check("Atlassian", "{} sesion".format(product), "ok", "Conectado como {}".format(me.get("displayName"))))
        except Exception as exc:
            checks.append(_check("Atlassian", "{} sesion".format(product), "error", str(exc), fix))
    return checks


def _certificate_checks(ctx: Dict[str, Any]) -> List[Dict[str, str]]:
    try:
        from devtool.java.certificates import invoke_cert_setup

        java_home = ctx.get("javaHome")
        if not java_home:
            return [_check("Certificados", "Dominios de domains.json", "warn", "No hay JAVA_HOME activo", "dev-tool Env")]
        res = invoke_cert_setup(ctx["config"], ctx["configDir"], ctx.get("domainsPath"), check_only=True, java_home=java_home)
        results = res if isinstance(res, list) else [res]
        missing = [c for item in results for c in item.get("certificates", []) if c.get("status") != "Ya existe"]
        if missing:
            return [_check("Certificados", "Dominios de domains.json", "warn", "{} certificado(s) sin instalar o sin conexion".format(len(missing)), "dev-tool Certs")]
        return [_check("Certificados", "Dominios de domains.json", "ok", "Todos instalados en el JDK activo")]
    except Exception as exc:
        return [_check("Certificados", "Dominios de domains.json", "warn", str(exc), "dev-tool Certs")]


def _dev_checks() -> List[Dict[str, str]]:
    checks = []
    if shutil.which("pytest") or _module_available("pytest"):
        checks.append(_check("Desarrollo", "pytest", "ok", "disponible"))
    else:
        checks.append(_check("Desarrollo", "pytest", "info", "No instalado", "python -m pip install pytest"))
    return checks


def _module_available(name: str) -> bool:
    import importlib.util

    return importlib.util.find_spec(name) is not None


def invoke_doctor(ctx: Dict[str, Any], online: bool = False) -> Dict[str, Any]:
    scope = get_config_value(ctx["config"], "scope", "User")
    future = _future_path_entries()
    all_checks: List[Dict[str, str]] = []
    all_checks += _shell_checks(future)
    all_checks += _config_checks(ctx)
    all_checks += _java_checks(ctx, future, scope)
    all_checks += _truststore_checks(ctx, scope)
    all_checks += _maven_checks(ctx, future, scope)
    all_checks += _profile_checks()
    all_checks += _service_checks(ctx)
    all_checks += _atlassian_checks(ctx, online)
    if online:
        all_checks += _certificate_checks(ctx)
    all_checks += _dev_checks()

    icons = {"ok": "Ok", "warn": "Warn", "error": "Error", "info": "Info"}
    from itertools import groupby

    for area, group in groupby(all_checks, key=lambda c: c["area"]):
        ui.write_log(area, "Step")
        for c in group:
            ui.write_log("{:<26} {}".format(c["name"], c["detail"]), icons[c["status"]])
            if c["fix"] and c["status"] != "ok":
                print("      {} {}".format(ui.get_icon("Hint"), c["fix"]))

    summary = {s: sum(1 for c in all_checks if c["status"] == s) for s in ("ok", "warn", "error", "info")}
    print("")
    level = "Error" if summary["error"] else ("Warn" if summary["warn"] else "Ok")
    ui.write_log("Resultado: {} ok, {} avisos, {} errores".format(summary["ok"], summary["warn"], summary["error"]), level)
    result = {"summary": summary, "checks": all_checks}
    if summary["error"]:
        raise ErrorWithData("Doctor encontro {} error(es).".format(summary["error"]), result)
    return result
