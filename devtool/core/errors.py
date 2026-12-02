"""Errores de dev-tool: de uso (exit 2) o de ejecucion (exit 1, con error.code opcional).

Equivalente a lib/core/Errors.ps1 e Interactive.ps1 de la version PowerShell.
"""

import re
from typing import List, Optional


class UsageError(Exception):
    """Error de invocacion: falta un parametro, accion invalida, o algo que necesita a una persona.

    Se reporta con exit code 2 (igual que New-UsageError en PowerShell).
    """


class ErrorWithData(Exception):
    """Error de ejecucion que trae su `data` ya armada (p.ej. Config Validate: la lista completa de
    resultados, no solo los que fallaron), para que el JSON de salida llene `data` incluso al fallar.

    AGENTS.md: "Doctor, Config Validate, Dev Test y Dev Lint llenan data tambien cuando fallan"."""

    def __init__(self, message: str, data):
        super().__init__(message)
        self.data = data


class DevToolError(Exception):
    """Error de ejecucion con un codigo estable (p.ej. COOKIE_EXPIRED) que llega a error.code en el
    JSON, para que un agente reaccione sin depender del texto del mensaje."""

    def __init__(self, message: str, code: Optional[str] = None):
        super().__init__(message)
        self.code = code


# Sugerencias para errores conocidos (se busca en el mensaje y en la salida del comando que fallo).
# Mismo contenido que $script:ErrorHints en lib/core/Errors.ps1, para no perder cobertura al migrar.
ERROR_HINTS: List[tuple] = [
    (
        r"cookie|redirige al login|pagina de login|No autenticado",
        'La cookie de Atlassian vencio: copia tenant.session.token del navegador (F12 > Application > '
        'Cookies) y ejecuta: dev-tool Jira SetCookie -FromClipboard',
    ),
    (
        r"administrador|Access.*denied|Acceso denegado|permiso de escritura|UnauthorizedAccess",
        'Evita el administrador: deja "scope": "User" y "certificates.userTruststore": "auto" en '
        'settings.json. Si de verdad hace falta, abre la terminal como administrador. En una laptop '
        'corporativa, un "Acceso denegado" al lanzar dev-tool (antes de que haga nada) suele ser el '
        'antivirus/EDR (CrowdStrike, Defender, AppLocker) bloqueando el proceso o la escritura en '
        '%LOCALAPPDATA%\\dev-tool; reportalo a IT/seguridad con la hora exacta para que lo busquen en su '
        'consola (ahi, no en este log, queda el detalle de por que bloqueo).',
    ),
    (
        r"puerto .* en uso|already in use|Address already|BindException",
        'Otro proceso usa el puerto. Revisa cual con: Get-NetTCPConnection -LocalPort <puerto> | Select OwningProcess',
    ),
    (r"jar de H2", 'Descargalo con: dev-tool H2 Download'),
    (
        r"keytool|JDK invalido|java\.exe|necesita Java|version de Java|javaVersion",
        'Revisa los JDK disponibles con: dev-tool Versions',
    ),
    (
        r"no responde en|no esta corriendo|Levantalo primero|no esta levantad",
        'Levanta el servicio primero (accion Start) y verifica con la accion Status.',
    ),
    (r"JSON invalido", 'Hay un error de sintaxis en el archivo de configuracion (comas, llaves o comillas).'),
    (r"input line is too long|demasiado larga", 'Mueve Kafka a una ruta corta sin espacios, por ejemplo C:\\kafka.'),
    (r"PKIX|SSLHandshake|unable to find valid certification", 'Instala los certificados del dominio con: dev-tool Certs'),
    (r"Sin permisos|HTTP 403", 'Tu usuario no tiene permisos sobre ese recurso en Atlassian.'),
    (r"No encontrado \(revisa|HTTP 404", 'Revisa la clave del ticket, el id de la pagina o el espacio.'),
    (
        r"No existe el archivo|No se encontro .* en|no existe en|NO EXISTE",
        'Revisa la ruta configurada en el archivo de config/ correspondiente.',
    ),
]


def get_error_hint(text: str) -> Optional[str]:
    for pattern, hint in ERROR_HINTS:
        if re.search(pattern, text or "", re.IGNORECASE):
            return hint
    return None
