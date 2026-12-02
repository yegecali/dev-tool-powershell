"""Hash MD5/SHA y HMAC con salida hexadecimal o Base64. Equivalente a lib/utils/Hash.ps1."""

import hashlib
import hmac as hmac_mod
from typing import List, Optional

from devtool.utils.textio import get_input_bytes, resolve_encoding, to_base64_text

HASH_ALGORITHMS: List[str] = ["MD5", "SHA1", "SHA256", "SHA384", "SHA512"]

_HASHLIB_NAMES = {"MD5": "md5", "SHA1": "sha1", "SHA256": "sha256", "SHA384": "sha384", "SHA512": "sha512"}


def compute_hash(
    text: Optional[str] = None,
    input_file: Optional[str] = None,
    encoding: Optional[str] = None,
    algorithm: str = "SHA256",
    fmt: str = "Hex",
    key: Optional[str] = None,
    url_safe: bool = False,
) -> List[str]:
    alg = algorithm.replace("-", "").upper()
    if alg == "ALL":
        lines = []
        for a in HASH_ALGORITHMS:
            digest = compute_hash(text=text, input_file=input_file, encoding=encoding, algorithm=a, fmt=fmt, key=key, url_safe=url_safe)[0]
            lines.append("{:<7} {}".format(a, digest))
        return lines

    if alg not in HASH_ALGORITHMS:
        raise Exception("Algoritmo no soportado: '{}'. Usa: {} o All.".format(algorithm, ", ".join(HASH_ALGORITHMS)))
    if fmt not in ("Hex", "HEX", "Base64"):
        raise Exception("Formato no valido: '{}'. Usa Hex, HEX (mayusculas) o Base64.".format(fmt))

    if input_file:
        with open(input_file, "rb") as fh:
            data = fh.read()
    else:
        data = get_input_bytes(text, None, encoding)

    hashlib_name = _HASHLIB_NAMES[alg]
    if key:
        key_bytes = key.encode(resolve_encoding(encoding))
        digest = hmac_mod.new(key_bytes, data, hashlib_name).digest()
    else:
        digest = hashlib.new(hashlib_name, data).digest()

    if fmt == "Base64":
        result = to_base64_text(digest, url_safe=url_safe)
    else:
        hex_digest = digest.hex()
        result = hex_digest.upper() if fmt == "HEX" else hex_digest

    return [result]
