"""Puertos TCP en escucha y proceso que los usa. Equivalente a lib/utils/Ports.ps1.

Sin PowerShell ni dependencias de terceros (decision explicita: ver MIGRATION_PYTHON.md), esto usa
`netstat -ano` (igual que el fallback que la version PowerShell ya usaba cuando Get-NetTCPConnection
no estaba disponible) y `tasklist` para el nombre del proceso.

Limitacion real de este enfoque (aceptada a proposito): `tasklist` no da la linea de comando
completa ni la ruta del ejecutable, que es lo que la version PowerShell usaba (via
Get-CimInstance Win32_Process) para distinguir "es Kafka" de "es un java cualquiera", mostrar el
classpath resumido, la ruta del .exe y la hora de inicio. Aqui todo eso sale vacio/None: solo se
sabe el PID y el nombre del proceso. La deteccion de Label queda reducida a procesos cuyo propio
nombre de ejecutable ya lo dice (redis-server, memurai).
"""

import csv
import io
import re
from typing import Dict, List, Optional

from devtool.core.process_run import run_native

# Procesos que nunca se matan desde aqui.
PROTECTED_PROCESSES = ["System", "Idle", "svchost", "wininit", "services", "lsass", "csrss", "smss", "winlogon"]

_NETSTAT_LINE = re.compile(r"^\s*TCP\s+(\S+):(\d+)\s+\S+\s+(LISTENING|ESCUCHANDO)\s+(\d+)", re.IGNORECASE)

_KNOWN_BY_NAME = {"redis-server": "Redis", "memurai": "Redis"}


def tasklist_names() -> Dict[int, str]:
    """PID -> nombre de imagen (sin .exe), via `tasklist /fo csv /nh`."""
    r = run_native("tasklist", ["/fo", "csv", "/nh"], silent=True, allow_failure=True)
    names: Dict[int, str] = {}
    if r.exit_code != 0:
        return names
    for row in csv.reader(io.StringIO("\n".join(r.output))):
        if len(row) < 2:
            continue
        try:
            pid = int(row[1])
        except ValueError:
            continue
        name = row[0]
        names[pid] = name[:-4] if name.lower().endswith(".exe") else name
    return names


def get_tcp_listeners(ports: Optional[List[int]] = None) -> List[dict]:
    r = run_native("netstat", ["-ano", "-p", "TCP"], silent=True, allow_failure=True)
    grouped: Dict[tuple, set] = {}
    for line in r.output:
        m = _NETSTAT_LINE.match(line)
        if not m:
            continue
        port = int(m.group(2))
        if ports and port not in ports:
            continue
        pid = int(m.group(4))
        grouped.setdefault((port, pid), set()).add(m.group(1))
    rows = [{"port": port, "pid": pid, "address": ", ".join(sorted(addrs))} for (port, pid), addrs in grouped.items()]
    rows.sort(key=lambda row: (row["port"], row["pid"]))
    return rows


def get_process_label(name: str) -> str:
    return _KNOWN_BY_NAME.get((name or "").lower(), "")


def get_port_process_info(pid: int, name_cache: Optional[Dict[int, str]] = None) -> dict:
    cache = name_cache if name_cache is not None else tasklist_names()
    name = cache.get(pid, "?")
    return {
        "pid": pid, "name": name, "path": None, "commandLine": "", "startTime": None,
        "label": get_process_label(name), "protected": pid <= 4 or name in PROTECTED_PROCESSES,
    }


def format_short_command(command_line: str) -> str:
    if command_line:
        return command_line
    return "(no disponible: sin PowerShell/wmic solo se ve el nombre del proceso y el PID)"
