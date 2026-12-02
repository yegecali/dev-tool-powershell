"""Actualizar la cookie (SetCookie): validarla y guardarla. Equivalente a
lib/atlassian/CookieUpdate.ps1."""

import os
import re
from typing import Any, Dict, List, Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, read_json_file
from devtool.core.errors import DevToolError, UsageError
from devtool.core.interactive import assert_interactive


def read_atlassian_cookie_input(cfg: Dict[str, Any], cookie: Optional[str], from_clipboard: bool) -> str:
    if cookie:
        return cookie
    if from_clipboard:
        from devtool.utils.textio import paste_from_clipboard

        value = paste_from_clipboard()
        if not value:
            raise UsageError("El portapapeles esta vacio: copia la cookie del navegador y vuelve a intentar.")
        ui.write_log("Cookie tomada del portapapeles.")
        return value
    assert_interactive("Pedir la cookie", 'Pasala con -Cookie "<valor>" o -FromClipboard.')
    raise UsageError('Pasa la cookie con -Cookie "<valor>" o -FromClipboard.')


def test_atlassian_cookie_login(cfg: Dict[str, Any], token: str, expires_at) -> str:
    from devtool.atlassian.http import call_atlassian_api
    from devtool.core.errors import DevToolError

    test_cfg = {
        "product": cfg["product"], "baseUrl": cfg["baseUrl"], "timeoutSec": cfg["timeoutSec"],
        "cookieExpiresAt": expires_at,
        "headers": {"Accept": "application/json", "X-Atlassian-Token": "no-check", "Cookie": "{}={}".format(cfg["cookieName"], token)},
    }
    path = "/wiki/rest/api/user/current" if cfg["product"] == "Confluence" else "/rest/api/3/myself"
    try:
        me = call_atlassian_api(test_cfg, path)
    except Exception as exc:
        msg = re.sub(r" Actualizala con:.*$", "", str(exc))
        raise DevToolError("La cookie nueva no funciona: {} No se guardo nada.".format(msg), "COOKIE_INVALID")
    display_name = get_config_value(me, "displayName", "?")
    ui.write_log("Cookie valida: conectado como {}".format(display_name), "Ok")
    return display_name


def save_atlassian_cookie_env(var_name: str, token: str) -> str:
    from devtool.java.env import send_environment_change, set_env_registry_value

    stored_in = "variable de entorno de usuario {}".format(var_name)
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se actualizaria {}".format(stored_in))
        return stored_in
    set_env_registry_value(var_name, token, "User")
    os.environ[var_name] = token
    send_environment_change()
    ui.write_log("Cookie guardada en la {}.".format(stored_in), "Ok")
    return stored_in


def save_atlassian_cookie_files(cfg: Dict[str, Any], token: str, related_config_paths: List[str]) -> str:
    old = cfg.get("cookieLiteral")
    main_path = cfg["configPath"]
    files = [main_path]
    for p in related_config_paths or []:
        if p and os.path.exists(p) and os.path.abspath(p) != main_path:
            files.append(p)

    updated = []
    for f in files:
        is_main = os.path.abspath(f) == main_path
        current = str(get_config_value(read_json_file(f), "cookie", "") or "")
        # Los otros archivos solo se tocan si tenian exactamente la misma cookie literal
        if not is_main and (not old or current != old):
            continue
        if not runtime.dry_run:
            with open(f, "r", encoding="utf-8") as fh:
                text = fh.read()
            new_text, n = re.subn(r'("cookie"\s*:\s*")[^"]*"', lambda m: m.group(1) + token + '"', text, count=1)
            with open(f, "w", encoding="utf-8", newline="\n") as fh:
                fh.write(new_text)
        updated.append(os.path.basename(f))

    stored_in = "archivo(s) {}".format(", ".join(updated))
    verb = "[DRY-RUN] Se actualizaria" if runtime.dry_run else "Cookie guardada en"
    ui.write_log("{} {}.".format(verb, stored_in), "Ok")
    return stored_in


def update_atlassian_cookie(
    config_path: str, product: str = "Jira", cookie: Optional[str] = None,
    from_clipboard: bool = False, no_verify: bool = False, related_config_paths: Optional[List[str]] = None,
) -> Dict[str, Any]:
    from devtool.atlassian.cookie import extract_atlassian_token, get_atlassian_cookie_info
    from devtool.atlassian.http import get_jira_config

    cfg = get_jira_config(config_path, product, allow_missing_cookie=True)
    ui.write_log("Actualizar la cookie de sesion de Atlassian ({})".format(cfg["baseUrl"]), "Step")

    raw = read_atlassian_cookie_input(cfg, cookie, from_clipboard)
    token = extract_atlassian_token(raw, cfg["cookieName"])
    if not token:
        raise UsageError("No se encontro el valor de '{}' en lo que pegaste. Copia solo el valor de esa cookie.".format(cfg["cookieName"]))
    info = get_atlassian_cookie_info(token)
    if info.expired:
        when = info.expires_at.astimezone().strftime("%Y-%m-%d %H:%M")
        raise UsageError("La cookie que pegaste ya esta vencida (vencio el {}). Recarga Jira en el navegador y copia la nueva.".format(when))

    user = None if no_verify else test_atlassian_cookie_login(cfg, token, info.expires_at)
    if cfg.get("cookieVar"):
        stored_in = save_atlassian_cookie_env(cfg["cookieVar"], token)
    else:
        stored_in = save_atlassian_cookie_files(cfg, token, related_config_paths or [])

    if info.expires_at:
        when = info.expires_at.astimezone().strftime("%Y-%m-%d %H:%M")
        from datetime import datetime, timezone

        left = info.expires_at - datetime.now(timezone.utc)
        ui.write_log("La cookie vence el {} ({}).".format(when, ui.format_relative_time(left)))

    return {
        "product": product, "storedIn": stored_in, "verified": not no_verify, "user": user,
        "expiresAt": info.expires_at.isoformat() if info.expires_at else None, "dryRun": bool(runtime.dry_run),
    }
