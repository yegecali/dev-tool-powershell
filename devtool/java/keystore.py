"""Operaciones sobre el keystore (cacerts) con keytool: huellas, alias y permisos de escritura.

Equivalente a lib/java/Keystore.ps1.
"""

import hashlib
import os
import re
from typing import List, Optional, Set

from devtool.core.process_run import NativeResult, run_native


def get_java_keystore_path(java_home: str) -> str:
    for relative in (os.path.join("lib", "security", "cacerts"), os.path.join("jre", "lib", "security", "cacerts")):
        candidate = os.path.join(java_home, relative)
        if os.path.isfile(candidate):
            return candidate
    raise Exception("No se encontro cacerts dentro de {}".format(java_home))


def convert_to_keystore_alias(text: str) -> str:
    return re.sub(r"[^a-z0-9._-]", "-", text.lower())


def get_cert_fingerprints(der_bytes: bytes) -> List[str]:
    sha1 = hashlib.sha1(der_bytes).hexdigest().upper()
    sha256 = hashlib.sha256(der_bytes).hexdigest().upper()
    return [sha1, sha256]


def invoke_keytool(keytool: str, arguments: List[str], allow_failure: bool = False) -> NativeResult:
    # Fuerza ingles para poder parsear la salida independientemente del idioma del JDK.
    return run_native(keytool, ["-J-Duser.language=en"] + arguments, allow_failure=allow_failure)


def get_keystore_fingerprints(keytool: str, keystore: str, store_pass: str) -> Set[str]:
    res = invoke_keytool(keytool, ["-list", "-keystore", keystore, "-storepass", store_pass])
    if res.exit_code != 0:
        raise Exception("keytool -list fallo: {}".format(" ".join(res.output)))
    result: Set[str] = set()
    for line in res.output:
        m = re.search(r"\(SHA-?\d+\):\s*([0-9A-Fa-f:]{20,})", line)
        if m:
            result.add(m.group(1).replace(":", "").upper())
    return result


def test_keystore_alias(keytool: str, keystore: str, store_pass: str, alias: str) -> bool:
    res = invoke_keytool(keytool, ["-list", "-alias", alias, "-keystore", keystore, "-storepass", store_pass], allow_failure=True)
    return res.exit_code == 0


def test_writable(path: str) -> bool:
    try:
        with open(path, "r+b"):
            pass
        return True
    except OSError:
        return False


def assert_writable(path: str) -> None:
    if not test_writable(path):
        raise Exception(
            "Sin permiso de escritura sobre {}. Usa \"certificates.userTruststore\": \"auto\" en settings.json "
            "o ejecuta como administrador.".format(path)
        )
