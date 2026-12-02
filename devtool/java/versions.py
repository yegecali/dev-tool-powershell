"""Catalogo de versiones de Java/Maven (settings.json -> java.versions / maven.versions) y su
deteccion. Equivalente a lib/java/VersionCatalog.ps1 + lib/java/VersionSelect.ps1 (deteccion/busqueda;
la eleccion interactiva/no-interactiva vive en devtool/java/select.py)."""

import os
import re
import shutil
from dataclasses import dataclass
from typing import Any, Dict, List, Optional

from devtool.core.config import get_config_value, resolve_config_path
from devtool.java.env import get_env_registry_value
from devtool.core.process_run import run_native

TOOL_INFO = {
    "java": {"label": "Java", "exe": os.path.join("bin", "java.exe"), "env_var": "JAVA_HOME"},
    "maven": {"label": "Maven", "exe": os.path.join("bin", "mvn.cmd"), "env_var": "M2_HOME"},
}

DISCOVERY_ROOTS = [
    r"C:\Program Files\Java", r"C:\Program Files (x86)\Java", r"C:\Program Files\Eclipse Adoptium",
    r"C:\Program Files\Microsoft", r"C:\Program Files\Zulu", r"C:\Program Files\Amazon Corretto",
    r"C:\Program Files\BellSoft", r"C:\Program Files\Semeru",
    os.path.join(os.environ.get("USERPROFILE", ""), ".jdks"),
    r"C:\bin", r"C:\tools", r"C:\java", r"C:\dev", r"C:\maven", r"C:\Program Files\Apache", r"C:\Program Files\Maven",
]


@dataclass
class ToolEntry:
    tool: str
    name: str
    home: str
    version: Optional[str] = None
    vendor: str = ""
    valid: bool = False
    is_default: bool = False
    is_active: bool = False


def get_release_property(java_home: str, key: str) -> Optional[str]:
    release = os.path.join(java_home, "release")
    if not os.path.isfile(release):
        return None
    try:
        with open(release, "r", encoding="utf-8", errors="replace") as fh:
            text = fh.read()
    except OSError:
        return None
    m = re.search(r'^{}="?([^"\n]*)"?'.format(re.escape(key)), text, re.MULTILINE)
    return m.group(1) if m else None


def get_jdk_version(java_home: str) -> Optional[str]:
    v = get_release_property(java_home, "JAVA_VERSION")
    if v:
        return v
    java_exe = os.path.join(java_home, "bin", "java.exe")
    if os.path.isfile(java_exe):
        out = " ".join(run_native(java_exe, ["-version"], allow_failure=True, silent=True).output)
        m = re.search(r'version "([^"]+)"', out)
        if m:
            return m.group(1)
    return None


def get_maven_version(maven_home: str) -> Optional[str]:
    lib_dir = os.path.join(maven_home, "lib")
    if not os.path.isdir(lib_dir):
        return None
    for name in sorted(os.listdir(lib_dir)):
        m = re.match(r"^maven-core-(.+)\.jar$", name)
        if m:
            return m.group(1)
    return None


def get_java_major(version: str) -> str:
    m = re.match(r"^1\.(\d+)", version)
    if m:
        return m.group(1)
    m = re.match(r"^(\d+)", version)
    if m:
        return m.group(1)
    return version


def new_tool_entry(tool: str, home_path: str, name: Optional[str] = None) -> ToolEntry:
    info = TOOL_INFO[tool]
    valid = os.path.isfile(os.path.join(home_path, info["exe"]))
    version = None
    vendor = ""
    if valid:
        if tool == "java":
            version = get_jdk_version(home_path)
            vendor = get_release_property(home_path, "IMPLEMENTOR") or ""
        else:
            version = get_maven_version(home_path)
    if not name:
        if not version:
            name = os.path.basename(home_path.rstrip("\\/"))
        elif tool == "java":
            name = get_java_major(version)
        else:
            name = version
    return ToolEntry(tool=tool, name=name, home=home_path, version=version, vendor=vendor, valid=valid)


def get_tool_versions(config: Dict[str, Any], config_dir: str, tool: str) -> List[ToolEntry]:
    section = get_config_value(config, tool)
    default_name = None
    if isinstance(section, list):
        entries = section
    else:
        entries = get_config_value(section, "versions", []) if section else []
        legacy = get_config_value(section, "home") if section else None
        if not entries and legacy:
            entries = [{"home": legacy}]
        default_name = get_config_value(section, "default") if section else None

    scope = get_config_value(config, "scope", "User")
    active = get_env_registry_value(TOOL_INFO[tool]["env_var"], scope) or os.environ.get(TOOL_INFO[tool]["env_var"])

    entries_list: List[ToolEntry] = []
    for e in entries or []:
        home_path = resolve_config_path(get_config_value(e, "home"), config_dir)
        if not home_path:
            continue
        entry = new_tool_entry(tool, home_path, get_config_value(e, "name"))
        entry.is_active = bool(active) and active.rstrip("\\") == home_path
        if isinstance(e, dict) and e.get("default") is True:
            entry.is_default = True
        entries_list.append(entry)

    if default_name:
        for e in entries_list:
            if e.name == default_name:
                e.is_default = True
    if not any(e.is_default for e in entries_list):
        for e in entries_list:
            if e.valid:
                e.is_default = True
                break
    return entries_list


def find_tool_version(versions: List[ToolEntry], requested: str) -> Optional[ToolEntry]:
    r = requested.strip()

    def by_name(v):
        return v.name == r

    def by_version(v):
        if not v.version:
            return False
        if v.version == r or v.version.startswith(r + ".") or v.version.startswith(r + "_"):
            return True
        return bool(re.match(r"^1\.{}([._]|$)".format(re.escape(r)), v.version))

    def by_home(v):
        return v.home.rstrip("\\") == r or os.path.basename(v.home.rstrip("\\")) == r

    for check in (by_name, by_version, by_home):
        found = [v for v in versions if check(v)]
        if found:
            found.sort(key=lambda v: not v.valid)
            return found[0]
    return None


def format_tool_entry(v: ToolEntry) -> str:
    details = [x for x in (v.version, v.vendor) if x]
    flags = []
    if v.is_default:
        flags.append("default")
    if v.is_active:
        flags.append("activa")
    if not v.valid:
        flags.append("NO EXISTE")
    text = "{:<8} {:<32} {}".format(v.name, ", ".join(details), v.home)
    if flags:
        text += "  ({})".format(", ".join(flags))
    return text


def to_tool_entry_data(e: ToolEntry) -> Dict[str, Any]:
    return {
        "name": e.name, "version": e.version, "vendor": e.vendor, "home": e.home,
        "exists": e.valid, "default": e.is_default, "active": e.is_active,
    }


def find_installed_tools(config: Dict[str, Any], tool: str) -> List[ToolEntry]:
    info = TOOL_INFO[tool]
    roots = list(DISCOVERY_ROOTS) + [
        os.path.expandvars(p) for p in (get_config_value(config, "discoveryPaths", []) or [])
    ]
    candidates: List[str] = []
    for root in roots:
        if root and os.path.isdir(root):
            candidates.append(root)
            try:
                for name in os.listdir(root):
                    full = os.path.join(root, name)
                    if os.path.isdir(full):
                        candidates.append(full)
            except OSError:
                pass
    env_home = os.environ.get(info["env_var"])
    if env_home:
        candidates.append(env_home)
    exe_name = "java" if tool == "java" else "mvn"
    found_exe = shutil.which(exe_name)
    if found_exe:
        candidates.append(os.path.dirname(os.path.dirname(found_exe)))

    seen = set()
    results = []
    for c in candidates:
        norm = c.rstrip("\\/")
        key = norm.lower()
        if key in seen:
            continue
        seen.add(key)
        if norm.lower().endswith("\\jre"):
            continue
        if os.path.isfile(os.path.join(norm, info["exe"])):
            results.append(new_tool_entry(tool, norm))
    return results


def show_tool_versions(config: Dict[str, Any], config_dir: str, no_discovery: bool = False) -> Dict[str, Any]:
    from devtool.core import ui

    data: Dict[str, Any] = {}
    for tool in ("java", "maven"):
        label = TOOL_INFO[tool]["label"]
        configured = get_tool_versions(config, config_dir, tool)
        ui.write_log("{} configurado en settings.json ({}.versions)".format(label, tool), "Step")
        if not configured:
            ui.write_log("Ninguna version configurada.", "Warn")
        for e in configured:
            ui.write_log(format_tool_entry(e), "Info" if e.valid else "Warn")
        data[tool] = {"configured": [to_tool_entry_data(e) for e in configured], "discovered": []}

        if no_discovery:
            continue
        known = {e.home.lower() for e in configured}
        extra = [e for e in find_installed_tools(config, tool) if e.home.lower() not in known]
        data[tool]["discovered"] = [to_tool_entry_data(e) for e in extra]
        if not extra:
            ui.write_log("No se encontraron otras instalaciones de {}.".format(label), "Ok")
            continue
        ui.write_log("Instalaciones de {} encontradas que no estan en settings.json:".format(label), "Warn")
        for e in extra:
            ui.write_log(format_tool_entry(e))
    return data


def resolve_tool_java_home(
    json_obj: Dict[str, Any], config_dir: str, fallback_java_home: Optional[str],
    java_versions: List[ToolEntry], config_name: str,
) -> Optional[str]:
    java_home = resolve_config_path(get_config_value(json_obj, "javaHome"), config_dir)
    java_version = get_config_value(json_obj, "javaVersion")
    if not java_home and java_version:
        match = find_tool_version(java_versions, str(java_version))
        if not match or not match.valid:
            raise Exception("{}: javaVersion '{}' no existe en settings.json -> java.versions.".format(config_name, java_version))
        java_home = match.home
    return java_home or fallback_java_home
