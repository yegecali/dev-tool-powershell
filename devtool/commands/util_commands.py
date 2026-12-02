"""Comando Util: URL encode/decode, Base64, hash/HMAC y JWT. Equivalente a lib/utils/UtilCommands.ps1
(y la logica de Encoding.ps1 que no vive en devtool/textio.py)."""

import urllib.parse

from devtool.utils import hash_util, jwt_util
from devtool.core import ui
from devtool.core.registry import Action, Command, Param, register_command
from devtool.utils.textio import from_base64_text, get_input_bytes, get_input_text, to_base64_text, write_util_result


def _util_input():
    return [
        Param("Text", pipeline=True, help="Texto de entrada (tambien por pipeline)"),
        Param("InputFile", help="Archivo de entrada (bytes)"),
    ]


def _util_output():
    return [
        Param("OutFile", help="Guardar el resultado en un archivo"),
        Param("Copy", type="switch", help="Copiar el resultado al portapapeles"),
    ]


def _util_encoding():
    return Param("Encoding", default="UTF8", help="Codificacion del texto: UTF8, ASCII, Unicode, Latin1 u otra")


def _run_url_encode(p, ctx):
    value = get_input_text(p.get("Text"), p.get("InputFile"), "UTF8")
    form = bool(p.get("Form"))
    result = urllib.parse.quote_plus(value) if form else urllib.parse.quote(value, safe="")
    ui.write_log("URL encode ({})".format("form, espacio = +" if form else "RFC 3986, espacio = %20"), "Step")
    return write_util_result(result, copy=bool(p.get("Copy")), out_file=p.get("OutFile"))


def _run_url_decode(p, ctx):
    value = get_input_text(p.get("Text"), p.get("InputFile"), "UTF8")
    ui.write_log("URL decode", "Step")
    return write_util_result(urllib.parse.unquote_plus(value), copy=bool(p.get("Copy")), out_file=p.get("OutFile"))


def _run_b64_encode(p, ctx):
    data = get_input_bytes(p.get("Text"), p.get("InputFile"), p.get("Encoding"))
    url_safe = bool(p.get("UrlSafe"))
    source = "archivo {} ({} bytes)".format(p.get("InputFile"), len(data)) if p.get("InputFile") else "texto {}".format(p.get("Encoding") or "UTF8")
    ui.write_log("Base64 encode{} de {}".format(" URL-safe" if url_safe else "", source), "Step")
    return write_util_result(to_base64_text(data, url_safe=url_safe), copy=bool(p.get("Copy")), out_file=p.get("OutFile"))


def _run_b64_decode(p, ctx):
    value = get_input_text(p.get("Text"), p.get("InputFile"), "ASCII")
    data = from_base64_text(value)
    ui.write_log("Base64 decode ({} bytes)".format(len(data)), "Step")
    out_file = p.get("OutFile")
    if out_file:
        with open(out_file, "wb") as fh:
            fh.write(data)
        ui.write_log("Bytes guardados en {}".format(out_file), "Ok")
        return None
    encoding = p.get("Encoding") or "UTF8"
    decoded = data.decode(_resolve(encoding), errors="replace")
    if any(ord(c) < 0x20 and c not in "\r\n\t" for c in decoded):
        ui.write_log("El contenido parece binario; usa -OutFile <archivo> para guardarlo sin perder bytes.", "Warn")
    if p.get("Copy"):
        from devtool.utils.textio import copy_to_clipboard

        if copy_to_clipboard(decoded):
            ui.write_log("Copiado al portapapeles.", "Ok")
    return decoded


def _resolve(encoding: str) -> str:
    from devtool.utils.textio import resolve_encoding

    return resolve_encoding(encoding)


def _run_hash(p, ctx):
    lines = hash_util.compute_hash(
        text=p.get("Text"), input_file=p.get("InputFile"), encoding=p.get("Encoding"),
        algorithm=p.get("Algorithm") or "SHA256", fmt=p.get("Format") or "Hex", key=p.get("Key"), url_safe=bool(p.get("UrlSafe")),
    )
    out_file = p.get("OutFile")
    if out_file:
        with open(out_file, "w", encoding="utf-8", newline="\n") as fh:
            fh.write("\n".join(lines))
        ui.write_log("Guardado en {}".format(out_file), "Ok")
    if p.get("Copy"):
        from devtool.utils.textio import copy_to_clipboard

        if copy_to_clipboard("\n".join(lines)):
            ui.write_log("Copiado al portapapeles.", "Ok")
    return lines if len(lines) > 1 else lines[0]


def _run_jwt(p, ctx):
    return jwt_util.decode_jwt(text=p.get("Text"), input_file=p.get("InputFile"), key=p.get("Key"), copy=bool(p.get("Copy")), out_file=p.get("OutFile"))


register_command(
    Command(
        name="Util",
        help="Utilidades: URL, Base64, hash/HMAC y JWT (data = resultado)",
        group="Utilidades",
        actions=[
            Action(
                name="UrlEncode", help="URL encode (RFC 3986; -Form = formulario, espacio = +)", display="raw",
                params=_util_input() + [Param("Form", type="switch", help="application/x-www-form-urlencoded")] + _util_output(),
                run=_run_url_encode,
            ),
            Action(name="UrlDecode", help="URL decode", display="raw", params=_util_input() + _util_output(), run=_run_url_decode),
            Action(
                name="B64Encode", help="Base64 encode de texto o archivo", display="raw",
                params=_util_input() + [_util_encoding(), Param("UrlSafe", type="switch", help='Base64 URL-safe (JWT), sin "="')] + _util_output(),
                run=_run_b64_encode,
            ),
            Action(
                name="B64Decode", help="Base64 decode (normal o URL-safe); -OutFile guarda bytes", display="raw",
                params=_util_input() + [_util_encoding()] + _util_output(),
                run=_run_b64_decode,
            ),
            Action(
                name="Hash", help="Hash MD5/SHA (o HMAC con -Key)", display="raw",
                params=_util_input() + [
                    _util_encoding(),
                    Param("Algorithm", values=["MD5", "SHA1", "SHA256", "SHA384", "SHA512", "All"], default="SHA256", help="Algoritmo"),
                    Param("Format", values=["Hex", "HEX", "Base64"], case_sensitive=True, default="Hex", help="Hex, HEX (mayusculas) o Base64"),
                    Param("Key", secret=True, help="Clave para HMAC"),
                    Param("UrlSafe", type="switch", help="Base64 URL-safe"),
                ] + _util_output(),
                run=_run_hash,
            ),
            Action(
                name="Jwt", help="Decodifica un JWT: header, payload, fechas, estado; con -Key verifica HS256/384/512",
                params=_util_input() + [
                    Param("Key", secret=True, help="Secreto para verificar la firma"),
                    Param("OutFile", help="Guardar el payload (JSON) en un archivo"),
                    Param("Copy", type="switch", help="Copiar el payload al portapapeles"),
                ],
                run=_run_jwt,
            ),
        ],
    )
)
