"""Decodificacion de JWT: header, payload, fechas, vigencia y verificacion de firma HS*.

Equivalente a lib/utils/Jwt.ps1.
"""

import hashlib
import hmac as hmac_mod
import json
import re
from datetime import datetime, timezone
from typing import Optional

from devtool.core import ui
from devtool.core.config import get_config_value
from devtool.utils.textio import from_base64_text, get_input_text, to_base64_text

_CLAIM_LABELS = [("iat", "emitido"), ("nbf", "valido desde"), ("exp", "vence"), ("auth_time", "login")]
_OTHER_CLAIMS = ["iss", "sub", "aud", "azp", "scope", "client_id", "preferred_username", "email"]
_HMAC_ALGS = {"256": hashlib.sha256, "384": hashlib.sha384, "512": hashlib.sha512}


def _decode_segment(segment: str, name: str) -> str:
    try:
        return from_base64_text(segment).decode("utf-8")
    except Exception:
        raise Exception("JWT invalido: el {} no es Base64 URL-safe valido.".format(name))


def _pretty_json(text: str) -> str:
    try:
        return json.dumps(json.loads(text), indent=2, ensure_ascii=False)
    except Exception:
        return text


def decode_jwt(text: Optional[str] = None, input_file: Optional[str] = None, key: Optional[str] = None,
               copy: bool = False, out_file: Optional[str] = None) -> dict:
    token = get_input_text(text, input_file, "ASCII").strip().strip("\"'")
    token = re.sub(r"^(?i:(authorization:\s*)?bearer\s+)", "", token)
    parts = token.split(".")
    if len(parts) == 5:
        raise Exception("Es un JWE (token cifrado): el payload no se puede leer sin la clave privada.")
    if len(parts) != 3:
        raise Exception("JWT invalido: tiene {} partes separadas por '.', se esperan 3.".format(len(parts)))

    header_json = _decode_segment(parts[0], "header")
    payload_json = _decode_segment(parts[1], "payload")
    try:
        header = json.loads(header_json)
        payload = json.loads(payload_json)
    except Exception:
        raise Exception("JWT invalido: el header o el payload no son JSON.")
    alg = str(get_config_value(header, "alg", "?"))

    ui.write_log("JWT ({})".format(alg), "Step")
    print("   Header:")
    for line in _pretty_json(header_json).splitlines():
        print("     " + line)

    now = datetime.now(timezone.utc)
    dates = {}
    for claim, label in _CLAIM_LABELS:
        raw = get_config_value(payload, claim)
        if raw is None or not re.match(r"^\d+(\.\d+)?$", str(raw)):
            continue
        dt = datetime.fromtimestamp(float(raw), tz=timezone.utc)
        dates[claim] = dt
        ui.write_log(
            "{:<10} {:<13} {}  ({} UTC)  {}".format(
                claim, label, dt.astimezone().strftime("%Y-%m-%d %H:%M:%S"), dt.strftime("%Y-%m-%d %H:%M:%S"),
                ui.format_relative_time(dt - now),
            )
        )
    for claim in _OTHER_CLAIMS:
        v = get_config_value(payload, claim)
        if v is not None:
            text_v = ", ".join(v) if isinstance(v, list) else str(v)
            ui.write_log("{:<10} {}".format(claim, text_v))

    status = "no-exp"
    if "exp" in dates and dates["exp"] <= now:
        status = "expired"
        ui.write_log("Estado: VENCIDO {}".format(ui.format_relative_time(dates["exp"] - now)), "Error")
    elif "nbf" in dates and dates["nbf"] > now:
        status = "not-yet-valid"
        ui.write_log("Estado: aun no es valido (nbf {})".format(ui.format_relative_time(dates["nbf"] - now)), "Warn")
    elif "exp" in dates:
        status = "valid"
        ui.write_log("Estado: vigente, vence {}".format(ui.format_relative_time(dates["exp"] - now)), "Ok")
    else:
        ui.write_log("Estado: sin fecha de vencimiento (exp)", "Warn")

    signature = "not-verified"
    if not parts[2]:
        signature = "none"
        ui.write_log("Firma: ninguna (alg none / token sin firmar)", "Warn")
    elif key and re.match(r"^HS(256|384|512)$", alg):
        bits = re.match(r"^HS(256|384|512)$", alg).group(1)
        digestmod = _HMAC_ALGS[bits]
        expected_digest = hmac_mod.new(key.encode("utf-8"), "{}.{}".format(parts[0], parts[1]).encode("ascii"), digestmod).digest()
        expected = to_base64_text(expected_digest, url_safe=True)
        if expected == parts[2]:
            signature = "valid"
            ui.write_log("Firma: valida ({} con la clave indicada)".format(alg), "Ok")
        else:
            raise Exception("Firma invalida: el token no fue firmado con esa clave ({}).".format(alg))
    elif key:
        ui.write_log("Firma: no verificada ({} usa clave publica/privada; -Key solo verifica HS256/384/512)".format(alg), "Warn")
    else:
        ui.write_log("Firma: no verificada (usa -Key <secreto> para tokens HS256/384/512)")

    print("   Payload:")
    pretty = _pretty_json(payload_json)
    for line in pretty.splitlines():
        print("     " + line)
    if copy:
        from devtool.utils.textio import copy_to_clipboard

        if copy_to_clipboard(pretty):
            ui.write_log("Payload copiado al portapapeles.", "Ok")
    if out_file:
        with open(out_file, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(pretty)
        ui.write_log("Payload guardado en {}".format(out_file), "Ok")

    times = {k: v.strftime("%Y-%m-%dT%H:%M:%SZ") for k, v in dates.items()}
    expires_in_seconds = int((dates["exp"] - now).total_seconds()) if "exp" in dates else None
    return {
        "algorithm": alg, "status": status, "signature": signature, "expiresInSeconds": expires_in_seconds,
        "times": times, "header": header, "payload": payload,
    }
