"""Perfiles de Maven settings.xml (uno por empresa): configuracion, backup, restore, save, uso.

Equivalente a lib/java/MavenSettings.ps1 + lib/java/MavenSettingsActions.ps1.
"""

import datetime
import glob
import hashlib
import os
import re
import shutil
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, resolve_config_path
from devtool.core.errors import UsageError


@dataclass
class M2Profile:
    name: str
    file: str
    description: str = ""


@dataclass
class M2Config:
    target: str
    backup_dir: str
    profiles_dir: str
    max_backups: int
    profiles: List[M2Profile] = field(default_factory=list)


def get_m2_settings_config(config: Dict[str, Any], config_dir: str) -> M2Config:
    s = get_config_value(config, "mavenSettings")
    profiles_dir = resolve_config_path(get_config_value(s, "profilesDir", "maven-settings"), config_dir)

    profiles: List[M2Profile] = []
    for p in get_config_value(s, "profiles", []) or []:
        file = resolve_config_path(get_config_value(p, "file"), profiles_dir)
        if not file:
            continue
        name = get_config_value(p, "name") or os.path.splitext(os.path.basename(file))[0]
        profiles.append(M2Profile(name=name, file=file, description=get_config_value(p, "description", "")))

    if os.path.isdir(profiles_dir):
        known = {p.file.lower() for p in profiles}
        for xml_path in sorted(glob.glob(os.path.join(profiles_dir, "*.xml"))):
            if xml_path.lower() not in known:
                profiles.append(M2Profile(name=os.path.splitext(os.path.basename(xml_path))[0], file=xml_path))

    return M2Config(
        target=resolve_config_path(get_config_value(s, "target", r"%USERPROFILE%\.m2\settings.xml"), config_dir),
        backup_dir=resolve_config_path(get_config_value(s, "backupDir", r"%USERPROFILE%\.m2\settings-backups"), config_dir),
        profiles_dir=profiles_dir,
        max_backups=int(get_config_value(s, "maxBackups", 20)),
        profiles=profiles,
    )


def get_file_sha256(path: str) -> Optional[str]:
    if not os.path.isfile(path):
        return None
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest().upper()


def assert_m2_settings_xml(path: str) -> None:
    try:
        ET.parse(path)
    except ET.ParseError as exc:
        raise Exception("El archivo no es un XML valido ({}): {}".format(path, exc))


def _local_name(tag: str) -> str:
    return tag.split("}")[-1] if "}" in tag else tag


def get_m2_settings_summary(path: str) -> str:
    if not os.path.isfile(path):
        return "(no existe)"
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError:
        return "(XML invalido)"

    def child_text(node, name):
        for c in node:
            if _local_name(c.tag) == name:
                return (c.text or "").strip()
        return None

    def findall(name):
        return [el for el in root.iter() if _local_name(el.tag) == name]

    parts = []
    repo = child_text(root, "localRepository")
    if repo:
        parts.append("localRepository: {}".format(repo))
    mirrors = ["{} -> {}".format(child_text(m, "id") or "", child_text(m, "url") or "") for m in findall("mirror")]
    if mirrors:
        parts.append("mirrors: {}".format("; ".join(mirrors)))
    servers = [child_text(s, "id") or "" for s in findall("server")]
    if servers:
        parts.append("servers: {}".format(", ".join(servers)))
    active = [(el.text or "").strip() for el in findall("activeProfile")]
    if active:
        parts.append("activeProfiles: {}".format(", ".join(active)))
    proxies = ["{}:{}".format(child_text(p, "host") or "", child_text(p, "port") or "") for p in findall("proxy")]
    if proxies:
        parts.append("proxies: {}".format(", ".join(proxies)))
    return " | ".join(parts) if parts else "(sin mirrors/servers/proxies)"


def get_m2_active_profile(cfg: M2Config) -> Optional[M2Profile]:
    file_hash = get_file_sha256(cfg.target)
    if not file_hash:
        return None
    for p in cfg.profiles:
        if os.path.isfile(p.file) and get_file_sha256(p.file) == file_hash:
            return p
    return None


def find_m2_profile(cfg: M2Config, name: Optional[str]) -> M2Profile:
    if not name:
        raise Exception("Falta el perfil (-Profile).")
    p = next((x for x in cfg.profiles if x.name == name), None)
    if not p:
        raise Exception("No existe el perfil '{}'. Disponibles: {}".format(name, ", ".join(x.name for x in cfg.profiles)))
    if not os.path.isfile(p.file):
        raise Exception("El archivo del perfil '{}' no existe: {}".format(name, p.file))
    return p


def show_m2_settings(cfg: M2Config) -> Dict[str, Any]:
    active = get_m2_active_profile(cfg)
    ui.write_log("settings.xml actual: {}".format(cfg.target), "Step")
    if os.path.isfile(cfg.target):
        label = "perfil '{}'".format(active.name) if active else "no coincide con ningun perfil (haz Backup o Save antes de cambiar)"
        mtime = datetime.datetime.fromtimestamp(os.path.getmtime(cfg.target)).strftime("%Y-%m-%d %H:%M")
        ui.write_log("Modificado: {}  ->  {}".format(mtime, label), "Ok" if active else "Warn")
        ui.write_log(get_m2_settings_summary(cfg.target))
    else:
        ui.write_log("No existe (Maven usa la configuracion por defecto).", "Warn")

    ui.write_log("Perfiles en {}".format(cfg.profiles_dir), "Step")
    if not cfg.profiles:
        ui.write_log("No hay perfiles. Usa Save -Profile <nombre> para guardar el settings.xml actual.", "Warn")
    for i, p in enumerate(cfg.profiles, start=1):
        mark = "  (ACTIVO)" if active and active.file == p.file else ("  (NO EXISTE)" if not os.path.isfile(p.file) else "")
        desc = " - {}".format(p.description) if p.description else ""
        ui.write_log("[{}] {}{}{}".format(i, p.name, desc, mark), "Ok" if mark == "  (ACTIVO)" else "Info")

    return {
        "target": cfg.target, "exists": os.path.isfile(cfg.target), "activeProfile": active.name if active else None,
        "summary": get_m2_settings_summary(cfg.target) if os.path.isfile(cfg.target) else None,
        "profiles": [
            {"name": p.name, "description": p.description, "file": p.file, "exists": os.path.isfile(p.file),
             "active": bool(active and active.file == p.file)}
            for p in cfg.profiles
        ],
    }


def get_m2_backups(cfg: M2Config) -> List[str]:
    if not os.path.isdir(cfg.backup_dir):
        return []
    files = glob.glob(os.path.join(cfg.backup_dir, "settings-*.xml"))
    return sorted(files, key=lambda f: os.path.basename(f), reverse=True)


def backup_m2_settings(cfg: M2Config, reason: str = "manual") -> Optional[str]:
    if not os.path.isfile(cfg.target):
        ui.write_log("No hay settings.xml que respaldar en {}.".format(cfg.target), "Warn")
        return None
    active = get_m2_active_profile(cfg)
    tag = active.name if active else "sin-perfil"
    dest = os.path.join(cfg.backup_dir, "settings-{}-{}-{}.xml".format(datetime.datetime.now().strftime("%Y%m%d-%H%M%S"), tag, reason))
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Backup -> {}".format(dest))
        return dest
    os.makedirs(cfg.backup_dir, exist_ok=True)
    shutil.copy2(cfg.target, dest)
    ui.write_log("Backup: {}".format(dest), "Ok")
    if cfg.max_backups > 0:
        for old in get_m2_backups(cfg)[cfg.max_backups:]:
            try:
                os.remove(old)
            except OSError:
                pass
    return dest


def use_m2_settings_profile(cfg: M2Config, name: Optional[str]) -> Dict[str, Any]:
    p = find_m2_profile(cfg, name)
    ui.write_log("Activando perfil '{}' en {}".format(p.name, cfg.target), "Step")
    assert_m2_settings_xml(p.file)
    if get_file_sha256(cfg.target) == get_file_sha256(p.file):
        ui.write_log("El perfil '{}' ya esta activo.".format(p.name), "Ok")
        return {"profile": p.name, "changed": False, "backup": None}
    backup = backup_m2_settings(cfg, "antes-de-cambio")
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se copiaria {} -> {}".format(p.file, cfg.target))
        return {"profile": p.name, "changed": False, "backup": backup}
    os.makedirs(os.path.dirname(cfg.target), exist_ok=True)
    shutil.copy2(p.file, cfg.target)
    ui.write_log("settings.xml reemplazado por '{}'.".format(p.name), "Ok")
    ui.write_log(get_m2_settings_summary(cfg.target))
    return {"profile": p.name, "changed": True, "backup": backup}


def show_m2_backups(cfg: M2Config) -> List[Dict[str, Any]]:
    ui.write_log("Backups en {}".format(cfg.backup_dir), "Step")
    backups = get_m2_backups(cfg)
    if not backups:
        ui.write_log("No hay backups.", "Warn")
        return []
    for i, b in enumerate(backups, start=1):
        ui.write_log("[{}] {}".format(i, os.path.basename(b)))
    return [{"index": i + 1, "name": os.path.basename(b), "path": b} for i, b in enumerate(backups)]


def restore_m2_settings(cfg: M2Config, backup: str = "last") -> Dict[str, Any]:
    backups = get_m2_backups(cfg)
    file = None
    if backup == "last" or not backup:
        file = backups[0] if backups else None
    elif backup.isdigit() and 1 <= int(backup) <= len(backups):
        file = backups[int(backup) - 1]
    elif os.path.isfile(backup):
        file = backup
    else:
        file = next((b for b in backups if os.path.basename(b) == backup or os.path.splitext(os.path.basename(b))[0] == backup), None)
    if not file:
        raise Exception("No se encontro el backup '{}'. Usa la accion Backups para listarlos.".format(backup))

    ui.write_log("Restaurando {}".format(os.path.basename(file)), "Step")
    assert_m2_settings_xml(file)
    safety = backup_m2_settings(cfg, "antes-de-restaurar")
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se copiaria {} -> {}".format(file, cfg.target))
        return {"restored": file, "backupOfPrevious": safety}
    shutil.copy2(file, cfg.target)
    ui.write_log("settings.xml restaurado.", "Ok")
    return {"restored": file, "backupOfPrevious": safety}


def save_m2_settings_profile(cfg: M2Config, name: Optional[str], force: bool = False) -> Dict[str, Any]:
    if not name:
        raise UsageError("Falta el nombre del perfil (-Profile).")
    if not re.match(r"^[\w.-]+$", name):
        raise UsageError("El nombre del perfil solo puede tener letras, numeros, punto, guion y guion bajo.")
    if not os.path.isfile(cfg.target):
        raise Exception("No existe {}.".format(cfg.target))
    dest = os.path.join(cfg.profiles_dir, "{}.xml".format(name))
    if os.path.isfile(dest) and not force:
        raise UsageError("El perfil '{}' ya existe. Usa -Force para sobrescribirlo.".format(name))
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] {} -> {}".format(cfg.target, dest))
        return {"profile": name, "file": dest}
    os.makedirs(cfg.profiles_dir, exist_ok=True)
    shutil.copy2(cfg.target, dest)
    ui.write_log("settings.xml actual guardado como perfil '{}' ({}).".format(name, dest), "Ok")
    return {"profile": name, "file": dest}
