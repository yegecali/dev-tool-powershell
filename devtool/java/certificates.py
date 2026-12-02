"""Instalacion de los certificados de domains.json en el cacerts de un JDK.

Equivalente a lib/java/Certificates.ps1 + lib/java/TlsFetcher.ps1.

Limitacion conocida (sin dependencias de terceros): el modulo ssl de la libreria estandar de Python
(3.8-3.12) no expone la cadena completa de certificados presentada por el servidor, solo el
certificado hoja (ssl.SSLSocket.getpeercert(True)). La version PowerShell usa SslStream + el chain de
.NET para traer toda la cadena (hoja + intermedios + CA). Aca solo se importa el certificado hoja,
aunque "certificates.importChain" este en true. Para los usos tipicos de dev-tool (Nexus/Artifactory
con certificado autofirmado o de una CA interna en el propio host) el certificado hoja alcanza.
"""

import hashlib
import os
import socket
import ssl
import tempfile
import uuid
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Set
from urllib.parse import urlparse

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, read_json_file, resolve_config_path
from devtool.java.keystore import (
    assert_writable,
    convert_to_keystore_alias,
    get_cert_fingerprints,
    get_java_keystore_path,
    get_keystore_fingerprints,
    invoke_keytool,
    test_keystore_alias,
    test_writable,
)
from devtool.core.process_run import write_command_end, write_command_start
from devtool.java.truststore import get_user_truststore_path, sync_java_truststore_env
from devtool.java.env import get_env_registry_value


@dataclass
class DomainTarget:
    host: str
    port: int
    alias: str


def get_domain_list(path: str) -> List[DomainTarget]:
    json_obj = read_json_file(path)
    items = json_obj if isinstance(json_obj, list) else get_config_value(json_obj, "domains", [])
    result = []
    for item in items or []:
        if isinstance(item, str):
            text = item.strip()
            alias = None
            enabled = True
        else:
            text = str(get_config_value(item, "host", ""))
            port = get_config_value(item, "port")
            if port:
                text = "{}:{}".format(text, port)
            alias = get_config_value(item, "alias")
            enabled = bool(get_config_value(item, "enabled", True))
        if not text or not enabled:
            continue
        if "://" not in text:
            text = "https://{}".format(text)
        uri = urlparse(text)
        port_value = uri.port or 443
        result.append(DomainTarget(host=uri.hostname, port=port_value, alias=alias or uri.hostname))
    return result


class _LeafCertificate:
    def __init__(self, der_bytes: bytes, host: str):
        self.raw_data = der_bytes
        self._host = host

    @property
    def thumbprint(self) -> str:
        return hashlib.sha1(self.raw_data).hexdigest().upper()

    def get_subject_display(self) -> str:
        try:
            pem = ssl.DER_cert_to_PEM_cert(self.raw_data)
            decoded = ssl._ssl._test_decode_cert  # type: ignore[attr-defined]
            with tempfile.NamedTemporaryFile("w", suffix=".pem", delete=False) as fh:
                fh.write(pem)
                tmp_path = fh.name
            try:
                info = decoded(tmp_path)
            finally:
                os.unlink(tmp_path)
            subject = dict(x[0] for x in info.get("subject", ()))
            return subject.get("commonName", self._host)
        except Exception:
            return self._host


def get_domain_cert_chain(domain: DomainTarget, timeout_ms: int) -> List[_LeafCertificate]:
    target = "{}:{}".format(domain.host, domain.port)
    write_command_start("Http", "TLS {} (obtener certificado)".format(target))
    import time

    start = time.monotonic()
    try:
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        with socket.create_connection((domain.host, domain.port), timeout=timeout_ms / 1000) as sock:
            with ctx.wrap_socket(sock, server_hostname=domain.host) as ssock:
                der = ssock.getpeercert(binary_form=True)
        write_command_end(True, time.monotonic() - start, "1 certificado(s)")
        return [_LeafCertificate(der, domain.host)]
    except Exception as exc:
        write_command_end(False, time.monotonic() - start, "sin conexion")
        ui.write_log("{}: no se pudo obtener el certificado ({})".format(target, exc), "Error")
        return []


def resolve_cert_keystore(config: Dict[str, Any], config_dir: str, java_home: str, check_only: bool = False) -> Dict[str, Any]:
    keystore = resolve_config_path(get_config_value(config, "certificates.keystore"), config_dir)
    if keystore:
        return {"path": keystore, "userStore": False}

    keystore = get_java_keystore_path(java_home)
    mode = get_config_value(config, "certificates.userTruststore", "auto")
    user_store = get_user_truststore_path(java_home)
    use_user = mode == "always" or (mode == "auto" and (os.path.isfile(user_store) or (not check_only and not test_writable(keystore))))
    if not use_user:
        return {"path": keystore, "userStore": False}

    if os.path.isfile(user_store):
        return {"path": user_store, "userStore": True}
    if check_only:
        return {"path": keystore, "userStore": False}
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se crearia el truststore de usuario {} (copia de {})".format(user_store, keystore), "Warn")
        return {"path": keystore, "userStore": False}
    ui.write_log("Sin permisos sobre {} (o userTruststore=always): se usa un truststore de usuario.".format(keystore), "Warn")
    os.makedirs(os.path.dirname(user_store), exist_ok=True)
    import shutil

    shutil.copy2(keystore, user_store)
    ui.write_log("Truststore de usuario creado: {}".format(user_store), "Ok")
    return {"path": user_store, "userStore": True}


def import_keystore_cert(store: Dict[str, Any], cert: _LeafCertificate, alias: str, target: str) -> str:
    if store["backup"] and not store["backupDone"]:
        import datetime

        backup_path = "{}.bak-{}".format(store["path"], datetime.datetime.now().strftime("%Y%m%d-%H%M%S"))
        import shutil

        shutil.copy2(store["path"], backup_path)
        ui.write_log("Backup del keystore: {}".format(backup_path))
        store["backupDone"] = True

    replaced = test_keystore_alias(store["keytool"], store["path"], store["pass"], alias)
    if replaced:
        invoke_keytool(store["keytool"], ["-delete", "-alias", alias, "-keystore", store["path"], "-storepass", store["pass"]])
    cert_file = os.path.join(store["tempDir"], "{}.cer".format(alias))
    with open(cert_file, "wb") as fh:
        fh.write(cert.raw_data)
    res = invoke_keytool(
        store["keytool"],
        ["-importcert", "-noprompt", "-trustcacerts", "-alias", alias, "-file", cert_file, "-keystore", store["path"], "-storepass", store["pass"]],
    )
    if res.exit_code != 0:
        ui.write_log("{}: fallo importando '{}': {}".format(target, alias, " ".join(res.output)), "Error")
        return "ERROR import"
    store["known"].update(get_cert_fingerprints(cert.raw_data))
    return "Reemplazado" if replaced else "Importado"


def install_domain_certs(
    store: Dict[str, Any], domain: DomainTarget, timeout_ms: int, import_chain: bool, force: bool = False, check_only: bool = False
) -> List[Dict[str, str]]:
    target = "{}:{}".format(domain.host, domain.port)
    chain = get_domain_cert_chain(domain, timeout_ms)
    if not chain:
        return [{"target": target, "alias": "-", "subject": "-", "status": "ERROR conexion"}]
    if not import_chain:
        chain = chain[:1]

    rows = []
    for i, cert in enumerate(chain):
        alias = convert_to_keystore_alias(domain.alias if i == 0 else "{}-ca{}".format(domain.alias, i))
        present = bool(set(get_cert_fingerprints(cert.raw_data)) & store["known"])
        if present and not force:
            status = "Ya existe"
        elif check_only:
            status = "FALTA"
        elif runtime.dry_run:
            status = "Se importaria"
        else:
            status = import_keystore_cert(store, cert, alias, target)
        rows.append({"target": target, "alias": alias, "subject": cert.get_subject_display(), "status": status})
    return rows


def invoke_cert_setup(
    config: Dict[str, Any], config_dir: str, domains_path: Optional[str], force: bool = False,
    check_only: bool = False, java_home: Optional[str] = None,
) -> Dict[str, Any]:
    if not java_home:
        java_home = os.environ.get("JAVA_HOME")
    if not java_home:
        raise Exception("No hay versiones de Java en settings.json ni JAVA_HOME definido.")
    keytool = os.path.join(java_home, "bin", "keytool.exe")
    if not os.path.isfile(keytool):
        raise Exception("No se encontro keytool en {}".format(keytool))
    if not domains_path:
        raise Exception("No hay domains.json configurado.")

    ks = resolve_cert_keystore(config, config_dir, java_home, check_only)
    store_pass = os.path.expandvars(get_config_value(config, "certificates.storePassword", "changeit"))
    import_chain = bool(get_config_value(config, "certificates.importChain", True))
    timeout_ms = int(get_config_value(config, "certificates.timeoutSeconds", 10)) * 1000

    ui.write_log("{} certificados en {}".format("Verificando" if check_only else "Instalando", ks["path"]), "Step")
    ui.write_log("Dominios: {}".format(domains_path))
    domains = get_domain_list(domains_path)
    if not domains:
        ui.write_log("No hay dominios habilitados en el archivo.", "Warn")
        return {"jdk": java_home, "keystore": ks["path"], "userTruststore": ks["userStore"], "checkOnly": check_only, "certificates": []}

    if not check_only and not runtime.dry_run:
        assert_writable(ks["path"])
    store = {
        "keytool": keytool, "path": ks["path"], "pass": store_pass, "backupDone": False,
        "known": get_keystore_fingerprints(keytool, ks["path"], store_pass),
        "backup": bool(get_config_value(config, "certificates.backup", True)),
        "tempDir": os.path.join(tempfile.gettempdir(), "cacerts-devtool-{}".format(uuid.uuid4().hex)),
    }
    os.makedirs(store["tempDir"], exist_ok=True)
    try:
        summary: List[Dict[str, str]] = []
        for domain in domains:
            summary.extend(install_domain_certs(store, domain, timeout_ms, import_chain, force=force, check_only=check_only))
    finally:
        import shutil

        shutil.rmtree(store["tempDir"], ignore_errors=True)

    for row in summary:
        print("  {:<30} {:<20} {:<30} {}".format(row["target"], row["alias"], row["subject"], row["status"]))

    if ks["userStore"] and not check_only:
        active_home = get_env_registry_value("JAVA_HOME", get_config_value(config, "scope", "User")) or ""
        if active_home.rstrip("\\") == java_home.rstrip("\\"):
            sync_java_truststore_env(config, java_home)
        else:
            ui.write_log("Este JDK no es el JAVA_HOME activo: JAVA_TOOL_OPTIONS se ajusta cuando lo actives con 'dev-tool Env'.")

    errors = sum(1 for r in summary if r["status"].startswith("ERROR"))
    if errors > 0:
        raise Exception("{} certificado(s)/dominio(s) con error.".format(errors))
    ui.write_log("Proceso de certificados terminado.", "Ok")
    return {
        "jdk": java_home, "keystore": ks["path"], "userTruststore": ks["userStore"], "checkOnly": check_only,
        "certificates": summary,
    }
