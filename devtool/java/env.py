"""Variables de entorno en el registro de Windows (User/Machine), PATH, y configuracion de
JAVA_HOME/M2_HOME/MAVEN_HOME. Equivalente a lib/java/EnvVariables.ps1 + lib/java/EnvSetup.ps1.

El PATH se guarda como REG_EXPAND_SZ para que %JAVA_HOME%\\bin se expanda y cambiar de JDK solo
cambie JAVA_HOME.
"""

import ctypes
import os
import shutil
from typing import Any, Dict, List, Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value
from devtool.core.errors import UsageError

try:
    import winreg
except ImportError:  # pragma: no cover - solo Windows
    winreg = None

_SCOPE_HIVE = {
    "User": (winreg.HKEY_CURRENT_USER if winreg else None, "Environment"),
    "Machine": (winreg.HKEY_LOCAL_MACHINE if winreg else None, r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment"),
}


def _open_key(scope: str, writable: bool = False):
    hive, path = _SCOPE_HIVE[scope]
    access = winreg.KEY_READ | (winreg.KEY_WRITE if writable else 0)
    return winreg.OpenKey(hive, path, 0, access)


def get_env_registry_value(name: str, scope: str) -> Optional[str]:
    try:
        with _open_key(scope) as key:
            value, _ = winreg.QueryValueEx(key, name)
            return value
    except (FileNotFoundError, OSError):
        return None


def set_env_registry_value(name: str, value: str, scope: str, kind: str = "String") -> None:
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] {} {} = {}".format(scope, name, value), "Warn")
        return
    reg_type = winreg.REG_EXPAND_SZ if kind == "ExpandString" else winreg.REG_SZ
    with _open_key(scope, writable=True) as key:
        winreg.SetValueEx(key, name, 0, reg_type, value)


def remove_env_registry_value(name: str, scope: str) -> None:
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se eliminaria {} {}".format(scope, name), "Warn")
        return
    try:
        with _open_key(scope, writable=True) as key:
            winreg.DeleteValue(key, name)
    except FileNotFoundError:
        pass


def send_environment_change() -> None:
    try:
        HWND_BROADCAST = 0xFFFF
        WM_SETTINGCHANGE = 0x001A
        SMTO_ABORTIFHUNG = 0x0002
        result = ctypes.c_long()
        ctypes.windll.user32.SendMessageTimeoutW(
            HWND_BROADCAST, WM_SETTINGCHANGE, 0, "Environment", SMTO_ABORTIFHUNG, 5000, ctypes.byref(result)
        )
    except Exception:
        pass


def set_env_variable(name: str, value: str, scope: str) -> None:
    current = get_env_registry_value(name, scope)
    if current == value:
        ui.write_log("{} ya apunta a {}".format(name, value), "Ok")
    else:
        set_env_registry_value(name, value, scope)
        if not runtime.dry_run:
            suffix = " (antes: {})".format(current) if current else ""
            ui.write_log("{} = {}{}".format(name, value, suffix), "Ok")
    if not runtime.dry_run:
        os.environ[name] = value


def format_path_entry(entry: str) -> str:
    return os.path.expandvars(entry).strip().rstrip("\\").lower()


def add_path_entries(entries: List[str], scope: str) -> None:
    raw = get_env_registry_value("Path", scope)
    current = [p for p in (raw.split(";") if raw else []) if p.strip()]
    current_norm = {format_path_entry(p) for p in current}

    to_add = [e for e in entries if format_path_entry(e) not in current_norm]
    for entry in entries:
        if entry not in to_add:
            ui.write_log("PATH ya contiene {}".format(entry), "Ok")
    if to_add:
        set_env_registry_value("Path", ";".join(to_add + current), scope, kind="ExpandString")
        for entry in to_add:
            ui.write_log("PATH += {}".format(entry), "Ok")

    session_norm = {format_path_entry(p) for p in os.environ.get("Path", "").split(";")}
    resolved = [os.path.expandvars(e) for e in entries if format_path_entry(e) not in session_norm]
    if resolved and not runtime.dry_run:
        os.environ["Path"] = ";".join(resolved + [os.environ.get("Path", "")])


def get_env_options(config: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "scope": get_config_value(config, "scope", "User"),
        "javaPath": bool(get_config_value(config, "java.addToPath", True)),
        "mavenPath": bool(get_config_value(config, "maven.addToPath", True)),
        "setMavenHome": bool(get_config_value(config, "maven.setMavenHome", True)),
    }


def invoke_env_setup(config: Dict[str, Any], java, maven) -> Dict[str, Any]:
    from devtool.java.truststore import sync_java_truststore_env

    t = get_env_options(config)
    ui.write_log("Configurando variables de entorno (scope: {})".format(t["scope"]), "Step")
    if t["scope"] not in ("User", "Machine"):
        raise Exception("scope debe ser 'User' o 'Machine' (valor: {})".format(t["scope"]))
    if t["scope"] == "Machine" and not ctypes.windll.shell32.IsUserAnAdmin():
        raise Exception("scope 'Machine' requiere ejecutar como administrador.")

    path_entries: List[str] = []

    if java:
        details = ", ".join(x for x in (java.version, java.vendor) if x)
        ui.write_log("Java {} ({})".format(java.name, details))
        set_env_variable("JAVA_HOME", java.home, t["scope"])
        if t["javaPath"]:
            path_entries.append(r"%JAVA_HOME%\bin")
        sync_java_truststore_env(config, java.home)
    else:
        ui.write_log("No hay versiones de Java en settings.json (java.versions), se omite JAVA_HOME.", "Warn")

    if maven:
        ui.write_log("Maven {}".format(maven.name))
        set_env_variable("M2_HOME", maven.home, t["scope"])
        if t["setMavenHome"]:
            set_env_variable("MAVEN_HOME", maven.home, t["scope"])
        if t["mavenPath"]:
            path_entries.append(r"%M2_HOME%\bin")
    else:
        ui.write_log("No hay versiones de Maven en settings.json (maven.versions), se omite M2_HOME.", "Warn")

    if path_entries:
        add_path_entries(path_entries, t["scope"])
    if not runtime.dry_run:
        send_environment_change()

    cmd = shutil.which("java")
    if java and not runtime.dry_run and cmd and not os.path.dirname(os.path.dirname(cmd)).lower().startswith(java.home.lower()):
        ui.write_log("Ojo: 'java' resuelve a {}. Revisa el PATH del sistema.".format(cmd), "Warn")
    ui.write_log("Variables configuradas. Abre una terminal nueva para que otros procesos las vean.", "Ok")
    return {
        "scope": t["scope"],
        "java": {"name": java.name, "version": java.version, "home": java.home} if java else None,
        "maven": {"name": maven.name, "version": maven.version, "home": maven.home} if maven else None,
        "dryRun": bool(runtime.dry_run),
    }


def show_env_status(config: Dict[str, Any], config_dir: str) -> Dict[str, Any]:
    from devtool.java.versions import show_tool_versions

    t = get_env_options(config)
    ui.write_log("Estado de variables de entorno (scope: {})".format(t["scope"]), "Step")
    variables: Dict[str, Optional[str]] = {}
    for name in ("JAVA_HOME", "M2_HOME", "MAVEN_HOME", "JAVA_TOOL_OPTIONS"):
        value = get_env_registry_value(name, t["scope"])
        variables[name] = value
        ui.write_log("{:<17} = {}".format(name, value if value else "(no definida)"))

    versions = show_tool_versions(config, config_dir, no_discovery=True)

    ui.write_log("Herramientas en el PATH de esta sesion", "Step")
    tools: Dict[str, Optional[str]] = {}
    for tool in ("java", "mvn", "keytool"):
        found = shutil.which(tool)
        tools[tool] = found
        if found:
            ui.write_log("{} -> {}".format(tool, found), "Ok")
        else:
            ui.write_log("{} no esta en el PATH de esta sesion".format(tool), "Warn")
    return {"scope": t["scope"], "variables": variables, "versions": versions, "tools": tools}
