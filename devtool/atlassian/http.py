"""Configuracion y capa HTTP de Atlassian (Jira y Confluence): cookie, errores y cookie vencida.

Equivalente a lib/atlassian/Http.ps1. Usa solo urllib.request de stdlib (sin dependencias de
terceros, igual que el resto de devtool/).
"""

import json
import os
import re
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from typing import Any, Dict, Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, read_json_file
from devtool.core.errors import DevToolError

_JIRA_MYSELF_CACHE: Dict[str, Any] = {}
_JIRA_FIELDS_CACHE: Dict[str, Any] = {}


def get_jira_config(path: str, product: str = "Jira", allow_missing_cookie: bool = False) -> Dict[str, Any]:
    from devtool.atlassian.cookie import extract_atlassian_token, get_atlassian_cookie_info, new_cookie_error

    data = read_json_file(path)
    file_name = os.path.basename(path)
    base_url = str(get_config_value(data, "baseUrl", "")).rstrip("/")
    if not re.match(r"^https?://", base_url):
        raise Exception("{}: 'baseUrl' invalido (ej. https://miempresa.atlassian.net).".format(file_name))
    email = get_config_value(data, "email", "")

    name = get_config_value(data, "cookieName", "tenant.session.token")
    configured = str(get_config_value(data, "cookie", "") or "")
    m = re.match(r"^\s*%([^%]+)%\s*$", configured)
    cookie_var = m.group(1) if m else None
    value = os.path.expandvars(configured).strip()
    missing = (not value) or bool(re.match(r"^%.+%$", value))
    if missing and not allow_missing_cookie:
        where = " (la variable de entorno {} no esta definida)".format(cookie_var) if cookie_var else ""
        raise new_cookie_error(product, "falta la cookie '{}' en {}{}.".format(name, file_name, where), "COOKIE_MISSING")

    token = None if missing else extract_atlassian_token(value, name)
    info = get_atlassian_cookie_info(token) if token else None
    cookie_header = None
    if not missing:
        cookie_header = value if "=" in value else "{}={}".format(name, value)

    return {
        "product": product,
        "configPath": os.path.abspath(path),
        "baseUrl": base_url,
        "email": email,
        "headers": {
            "Accept": "application/json",
            "Cookie": cookie_header,
            "X-Atlassian-Token": "no-check",
        },
        "cookieName": name,
        "cookieVar": cookie_var,
        "cookieLiteral": configured if not cookie_var else None,
        "cookieExpiresAt": info.expires_at if info else None,
        "subtaskIssueType": get_config_value(data, "subtaskIssueType"),
        "timeoutSec": int(get_config_value(data, "timeoutSeconds", 30)),
    }


def get_jira_error_message(exc: urllib.error.HTTPError, product: str = "Jira") -> str:
    status = exc.code
    parts = []
    try:
        detail = exc.read().decode("utf-8", errors="replace")
    except Exception:
        detail = ""
    if detail:
        try:
            j = json.loads(detail)
            parts.extend(get_config_value(j, "errorMessages", []) or [])
            errors = get_config_value(j, "errors")
            if errors and isinstance(errors, dict):
                parts.extend("{}: {}".format(k, v) for k, v in errors.items())
        except Exception:
            parts.append(detail)
    if not parts:
        parts.append(str(exc))
    if status == 403:
        prefix = "Sin permisos. "
    elif status == 404:
        prefix = "No encontrado (revisa la clave o el id). "
    elif status:
        prefix = "HTTP {}. ".format(status)
    else:
        prefix = ""
    return "{}: {}{}".format(product, prefix, " | ".join(str(p) for p in parts))


def call_atlassian_api(cfg: Dict[str, Any], path: str, method: str = "GET", body: Any = None, query: Optional[Dict[str, Any]] = None) -> Any:
    from devtool.atlassian.cookie import new_cookie_error

    if not cfg["headers"].get("Cookie"):
        raise new_cookie_error(cfg["product"], "no hay cookie de sesion configurada.", "COOKIE_MISSING")

    expires_at = cfg.get("cookieExpiresAt")
    if expires_at and expires_at <= datetime.now(timezone.utc):
        when = expires_at.astimezone().strftime("%Y-%m-%d %H:%M")
        raise new_cookie_error(cfg["product"], "la cookie de sesion esta vencida (vencio el {}).".format(when))

    uri = cfg["baseUrl"] + path
    if query:
        uri += "?" + urllib.parse.urlencode(query)

    json_body = None
    if body is not None:
        json_body = json.dumps(body, ensure_ascii=False)
    if method != "GET" and runtime.dry_run:
        ui.write_log("[DRY-RUN] {} {} {}".format(method, path, json_body or ""), "Warn")
        return None

    headers = {k: v for k, v in cfg["headers"].items() if k != "Cookie"}
    headers["Cookie"] = cfg["headers"]["Cookie"]
    data = json_body.encode("utf-8") if json_body is not None else None
    if data is not None:
        headers["Content-Type"] = "application/json; charset=utf-8"
    req = urllib.request.Request(uri, data=data, headers=headers, method=method)

    ui.write_log("{} {} {}".format(ui.get_icon("Http"), method, "{} {}".format(cfg["product"], path)), "Info")
    start = time.monotonic()
    ctx = ssl.create_default_context()
    try:
        with urllib.request.urlopen(req, timeout=cfg["timeoutSec"], context=ctx) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as exc:
        status = exc.code
        if status == 401:
            raise new_cookie_error(cfg["product"], "la cookie de sesion esta vencida o es invalida (HTTP 401).")
        if 300 <= status < 400:
            raise new_cookie_error(cfg["product"], "la cookie de sesion esta vencida o es invalida (Atlassian redirige al login).")
        raise Exception(get_jira_error_message(exc, cfg["product"]))
    except urllib.error.URLError as exc:
        raise Exception("{}: sin respuesta ({}).".format(cfg["product"], exc))

    elapsed = time.monotonic() - start
    ui.write_log("  {} ({:.0f}ms)".format(ui.get_icon("Ok"), elapsed * 1000), "Info")
    if raw.lstrip().startswith("<"):
        raise new_cookie_error(cfg["product"], "la cookie de sesion esta vencida o es invalida (se recibio la pagina de login).")
    if not raw:
        return None
    return json.loads(raw)
