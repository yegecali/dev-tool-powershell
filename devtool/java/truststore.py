"""Truststore de usuario (sin administrador): copia del cacerts en %LOCALAPPDATA%\\dev-tool\\truststores
que Java usa via JAVA_TOOL_OPTIONS cuando el cacerts del JDK no es escribible.

Equivalente a lib/java/Truststore.ps1.
"""

import os
import re

from devtool.core import runtime, ui
from devtool.core.config import get_config_value
from devtool.java.env import get_env_registry_value, remove_env_registry_value, send_environment_change, set_env_registry_value

_OPTIONS_RE = re.compile(r'\s*("-Djavax\.net\.ssl\.trustStore(Password)?=[^"]*"|-Djavax\.net\.ssl\.trustStore(Password)?=\S+)')


def get_user_truststore_path(java_home: str) -> str:
    name = re.sub(r"[^\w.-]", "_", os.path.basename(java_home.rstrip("\\")))
    return os.path.join(os.environ.get("LOCALAPPDATA", ""), "dev-tool", "truststores", name, "cacerts")


def remove_truststore_options(value: str) -> str:
    return _OPTIONS_RE.sub("", value or "").strip()


def sync_java_truststore_env(config, java_home: str) -> None:
    if get_config_value(config, "certificates.userTruststore", "auto") == "never":
        return
    var = get_config_value(config, "certificates.truststoreEnvVar", "JAVA_TOOL_OPTIONS")
    scope = get_config_value(config, "scope", "User")
    password = os.path.expandvars(get_config_value(config, "certificates.storePassword", "changeit"))
    current = get_env_registry_value(var, scope) or ""
    new = remove_truststore_options(current)

    store = get_user_truststore_path(java_home) if java_home else None
    if store and os.path.isfile(store):
        opt = "-Djavax.net.ssl.trustStore={}".format(store)
        if " " in opt:
            opt = '"{}"'.format(opt)
        new = "{} {} -Djavax.net.ssl.trustStorePassword={}".format(new, opt, password).strip()

    if new == current:
        return

    if new:
        set_env_registry_value(var, new, scope)
    else:
        remove_env_registry_value(var, scope)
    if not runtime.dry_run:
        if new:
            os.environ[var] = new
        else:
            os.environ.pop(var, None)
        send_environment_change()
    if store and os.path.isfile(store):
        ui.write_log("{} -> truststore de usuario ({})".format(var, store), "Ok")
    else:
        ui.write_log("{} sin truststore de usuario (Java usa el cacerts del JDK)".format(var), "Ok")
