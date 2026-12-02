"""Perfiles por empresa (config\\profiles.json) y estado del perfil activo
(%LOCALAPPDATA%\\dev-tool\\state.json).

Equivalente a lib/java/Profiles.ps1 + lib/java/ProfileUse.ps1.
"""

import datetime
import json
import os
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, read_json_file, resolve_config_path
from devtool.core.errors import UsageError
from devtool.java.env import get_env_registry_value, remove_env_registry_value, send_environment_change, set_env_variable

PROXY_VARS = ["HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY"]


@dataclass
class DevProfile:
    name: str
    description: str = ""
    java: Optional[str] = None
    maven: Optional[str] = None
    maven_settings: Optional[str] = None
    domains_file: Optional[str] = None
    install_certs: bool = False
    proxy: Optional[Dict[str, Optional[str]]] = None
    env: Dict[str, Optional[str]] = field(default_factory=dict)


@dataclass
class ProfilesConfig:
    path: str
    profiles: List[DevProfile] = field(default_factory=list)


def get_devtool_state_path() -> str:
    return os.path.join(os.environ.get("LOCALAPPDATA", ""), "dev-tool", "state.json")


def get_devtool_state() -> Dict[str, Any]:
    path = get_devtool_state_path()
    if os.path.isfile(path):
        try:
            with open(path, "r", encoding="utf-8") as fh:
                data = json.load(fh)
            return {"activeProfile": data.get("activeProfile"), "appliedAt": data.get("appliedAt"), "envKeys": data.get("envKeys", [])}
        except Exception:
            pass
    return {"activeProfile": None, "appliedAt": None, "envKeys": []}


def save_devtool_state(state: Dict[str, Any]) -> None:
    path = get_devtool_state_path()
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(state, fh, indent=2)


def get_profiles_config(path: str) -> ProfilesConfig:
    if not os.path.isfile(path):
        raise Exception("No existe {}. Crea config\\profiles.json (ver README).".format(path))
    json_obj = read_json_file(path)
    config_dir = os.path.dirname(os.path.abspath(path))
    profiles = []
    for p in get_config_value(json_obj, "profiles", []) or []:
        name = str(get_config_value(p, "name") or "")
        if not name:
            continue
        proxy_obj = get_config_value(p, "proxy")
        proxy = None
        if proxy_obj:
            http = get_config_value(proxy_obj, "http")
            proxy = {
                "HTTP_PROXY": http,
                "HTTPS_PROXY": get_config_value(proxy_obj, "https", http),
                "NO_PROXY": get_config_value(proxy_obj, "noProxy"),
            }
        env_obj = get_config_value(p, "env") or {}
        env_map = {k: (None if v is None else str(v)) for k, v in env_obj.items()}
        profiles.append(DevProfile(
            name=name, description=get_config_value(p, "description", ""), java=get_config_value(p, "java"),
            maven=get_config_value(p, "maven"), maven_settings=get_config_value(p, "mavenSettings"),
            domains_file=resolve_config_path(get_config_value(p, "domainsFile"), config_dir),
            install_certs=bool(get_config_value(p, "installCerts", False)), proxy=proxy, env=env_map,
        ))
    return ProfilesConfig(path=path, profiles=profiles)


def find_devtool_profile(cfg: ProfilesConfig, name: str) -> DevProfile:
    p = next((x for x in cfg.profiles if x.name == name), None)
    if not p:
        raise UsageError("No existe el perfil '{}'. Disponibles: {}".format(name, ", ".join(x.name for x in cfg.profiles)))
    return p


def show_devtool_profiles(cfg: ProfilesConfig) -> Dict[str, Any]:
    state = get_devtool_state()
    ui.write_log("Perfiles en {}".format(cfg.path), "Step")
    if not cfg.profiles:
        ui.write_log("No hay perfiles definidos.", "Warn")
    for p in cfg.profiles:
        active = p.name == state["activeProfile"]
        parts = []
        if p.java:
            parts.append("java {}".format(p.java))
        if p.maven:
            parts.append("maven {}".format(p.maven))
        if p.maven_settings:
            parts.append("settings.xml {}".format(p.maven_settings))
        if p.proxy:
            parts.append("proxy {}".format(p.proxy.get("HTTP_PROXY")))
        if p.env:
            parts.append("{} variable(s)".format(len(p.env)))
        if p.install_certs:
            parts.append("certificados")
        prefix = "{} - ".format(p.description) if p.description else ""
        ui.write_log("{:<16} {}{}".format(p.name, prefix, ", ".join(parts)), "Ok" if active else "Info")
    return {
        "active": state["activeProfile"], "appliedAt": state["appliedAt"],
        "profiles": [
            {"name": p.name, "description": p.description, "java": p.java, "maven": p.maven,
             "mavenSettings": p.maven_settings, "proxy": p.proxy, "env": p.env, "installCerts": p.install_certs,
             "active": p.name == state["activeProfile"]}
            for p in cfg.profiles
        ],
    }


def set_or_clear_env_variable(name: str, value: Optional[str], scope: str) -> None:
    if value is not None and str(value) != "":
        set_env_variable(name, os.path.expandvars(str(value)), scope)
        return
    if get_env_registry_value(name, scope) is not None:
        remove_env_registry_value(name, scope)
        if not runtime.dry_run:
            os.environ.pop(name, None)
        ui.write_log("{} eliminada".format(name), "Ok")


def get_profile_use_steps():
    def step_profile(p, ctx, state):
        state["cfg"] = get_profiles_config(ctx["profilesConfigPath"])
        state["profile"] = find_devtool_profile(state["cfg"], p.get("Name"))
        prof = state["profile"]
        ui.write_log("Perfil '{}'{}".format(prof.name, ": {}".format(prof.description) if prof.description else ""))

    def step_java_maven(p, ctx, state):
        from devtool.java.env import invoke_env_setup
        from devtool.java.select import select_tool_version

        prof = state["profile"]
        if not prof.java and not prof.maven:
            ui.write_log("El perfil no define java ni maven: se mantienen los actuales.")
            return
        state["java"] = select_tool_version(ctx["config"], ctx["configDir"], "java", prof.java) if prof.java else None
        maven = select_tool_version(ctx["config"], ctx["configDir"], "maven", prof.maven) if prof.maven else None
        invoke_env_setup(ctx["config"], state["java"], maven)

    def step_settings(p, ctx, state):
        from devtool.java.maven_settings import get_m2_settings_config, use_m2_settings_profile

        prof = state["profile"]
        if not prof.maven_settings:
            ui.write_log("El perfil no define mavenSettings: se mantiene el actual.")
            return
        use_m2_settings_profile(get_m2_settings_config(ctx["config"], ctx["configDir"]), prof.maven_settings)

    def step_proxy(p, ctx, state):
        prof = state["profile"]
        scope = get_config_value(ctx["config"], "scope", "User")
        previous = get_devtool_state()
        keys = []
        for var in PROXY_VARS:
            value = prof.proxy.get(var) if prof.proxy else None
            set_or_clear_env_variable(var, value, scope)
        for k, v in prof.env.items():
            set_or_clear_env_variable(k, v, scope)
            keys.append(k)
        for old in previous.get("envKeys") or []:
            if old and old not in prof.env:
                set_or_clear_env_variable(old, None, scope)
        state["envKeys"] = keys
        if not runtime.dry_run:
            send_environment_change()

    def step_certs(p, ctx, state):
        from devtool.java.certificates import invoke_cert_setup

        prof = state["profile"]
        if not (prof.install_certs or p.get("InstallCerts")):
            ui.write_log("El perfil no instala certificados (installCerts / -InstallCerts).")
            return
        domains = prof.domains_file or ctx.get("domainsPath")
        java_home = state.get("java").home if state.get("java") else None
        invoke_cert_setup(ctx["config"], ctx["configDir"], domains, check_only=False, java_home=java_home)

    def step_register(p, ctx, state):
        prof = state["profile"]
        if runtime.dry_run:
            ui.write_log("[DRY-RUN] Perfil activo: {}".format(prof.name))
            return {"profile": prof.name, "java": state.get("java").name if state.get("java") else None, "envKeys": state.get("envKeys", [])}
        save_devtool_state({
            "activeProfile": prof.name, "appliedAt": datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
            "envKeys": state.get("envKeys", []),
        })
        ui.write_log("Perfil activo: {}. Abre una terminal nueva para ver los cambios.".format(prof.name), "Ok")
        return {"profile": prof.name, "java": state.get("java").name if state.get("java") else None, "envKeys": state.get("envKeys", [])}

    return [
        {"name": "Perfil", "run": step_profile},
        {"name": "Java y Maven", "run": step_java_maven},
        {"name": "Maven settings.xml", "run": step_settings},
        {"name": "Proxy y variables", "run": step_proxy},
        {"name": "Certificados", "run": step_certs},
        {"name": "Registrar perfil activo", "run": step_register},
    ]
