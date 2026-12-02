"""Cookie de sesion de Atlassian (tenant.session.token, compartida por Jira y Confluence).

Equivalente a lib/atlassian/Cookie.ps1. Es un JWT: su campo "exp" permite saber sin red si esta
vencida.
"""

import json
import re
from datetime import datetime, timezone
from typing import Any, Dict, Optional

from devtool.core import ui
from devtool.core.config import get_config_value
from devtool.core.errors import DevToolError
from devtool.utils.textio import from_base64_text


def extract_atlassian_token(value: Optional[str], cookie_name: str = "tenant.session.token") -> Optional[str]:
    """El valor solo, "nombre=valor", el header Cookie completo o una linea de curl copiada de
    las DevTools -> el valor de la cookie buscada."""
    v = (value or "").strip().strip("\"'")
    if not v:
        return None
    m = re.search(r"(?i){}=([^;\s'\"]+)".format(re.escape(cookie_name)), v)
    if m:
        return m.group(1)
    v = re.sub(r"^(?i:cookie:\s*)", "", v)
    if re.search(r"[;=\s]", v):
        return None  # otro formato de header sin la cookie buscada
    return v


class CookieInfo:
    def __init__(self, is_jwt: bool = False, expires_at: Optional[datetime] = None, expired: bool = False):
        self.is_jwt = is_jwt
        self.expires_at = expires_at
        self.expired = expired


def get_atlassian_cookie_info(token: Optional[str]) -> CookieInfo:
    info = CookieInfo()
    parts = (token or "").split(".")
    if len(parts) != 3:
        return info
    try:
        payload = json.loads(from_base64_text(parts[1]).decode("utf-8"))
        info.is_jwt = True
        exp = get_config_value(payload, "exp")
        if exp is not None and re.match(r"^\d+", str(exp)):
            info.expires_at = datetime.fromtimestamp(float(exp), tz=timezone.utc)
            info.expired = info.expires_at <= datetime.now(timezone.utc)
    except Exception:
        pass
    return info


def new_cookie_error(product: str, message: str, code: str = "COOKIE_EXPIRED") -> DevToolError:
    return DevToolError(
        "{}: {} Actualizala con: dev-tool {} SetCookie -FromClipboard".format(product, message, product), code
    )


def get_atlassian_cookie_status(config_path: str, product: str = "Jira") -> Dict[str, Any]:
    from devtool.atlassian.http import get_jira_config

    try:
        cfg = get_jira_config(config_path, product, allow_missing_cookie=True)
    except Exception as exc:
        return {"status": "error", "detail": str(exc)}
    if not cfg["headers"].get("Cookie"):
        return {"status": "missing", "detail": "No hay cookie configurada", "expiresAt": None}
    if not cfg.get("cookieExpiresAt"):
        return {"status": "unknown", "detail": "Definida (no se puede leer su vencimiento)", "expiresAt": None}
    expires_at: datetime = cfg["cookieExpiresAt"]
    left = expires_at - datetime.now(timezone.utc)
    when = expires_at.astimezone().strftime("%Y-%m-%d %H:%M")
    if left.total_seconds() <= 0:
        status = "expired"
    elif left.total_seconds() < 24 * 3600:
        status = "expiring"
    else:
        status = "ok"
    if status == "expired":
        detail = "Vencida desde el {}".format(when)
    elif status == "expiring":
        detail = "Vence pronto: {} ({})".format(when, ui.format_relative_time(left))
    else:
        detail = "Vigente hasta el {} ({})".format(when, ui.format_relative_time(left))
    return {"status": status, "detail": detail, "expiresAt": expires_at.isoformat()}
