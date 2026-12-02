"""Quien usa un puerto, listar y liberar (sin tocar procesos del sistema); comando Port.

Equivalente a lib/utils/PortActions.ps1. Ver devtool/ports.py sobre la limitacion de no tener la
linea de comando completa del proceso (se eligio `tasklist`, sin dependencias de terceros).
"""

import time
from typing import List, Optional

from devtool.core import runtime, ui
from devtool.core.config import to_port_list
from devtool.core.errors import UsageError
from devtool.utils.ports import format_short_command, get_port_process_info, get_tcp_listeners, tasklist_names
from devtool.core.process_run import run_native
from devtool.core.registry import Action, Command, Param, register_command


def show_port_owner(ports: Optional[List[int]]) -> List[dict]:
    if not ports:
        raise UsageError("Falta el puerto (-Port 8080, o varios: -Port 8080,9092).")
    cache = tasklist_names()
    result = []
    for p in ports:
        listeners = get_tcp_listeners([p])
        if not listeners:
            ui.write_log("Puerto {} libre.".format(p), "Ok")
            result.append({"port": p, "free": True, "processes": []})
            continue
        procs = []
        for listener in listeners:
            info = get_port_process_info(listener["pid"], cache)
            label_suffix = " - {}".format(info["label"]) if info["label"] else ""
            ui.write_log("Puerto {} ocupado por {} (PID {}){}".format(p, info["name"], info["pid"], label_suffix), "Warn")
            ui.write_log("Escucha en: {}".format(listener["address"]))
            ui.write_log("Comando:    {}".format(format_short_command(info["commandLine"])))
            if info["protected"]:
                ui.write_log("Es un proceso del sistema: no se puede liberar desde dev-tool.", "Warn")
            else:
                ui.write_log("Para liberarlo: dev-tool Port Kill -Port {}".format(p))
            procs.append({
                "pid": info["pid"], "name": info["name"], "app": info["label"] or None, "address": listener["address"],
                "path": info["path"], "startTime": info["startTime"], "command": format_short_command(info["commandLine"]),
                "protected": info["protected"],
            })
        result.append({"port": p, "free": False, "processes": procs})
    return result


def show_tcp_listeners(filter_: Optional[str] = None) -> List[dict]:
    cache = tasklist_names()
    rows = []
    for listener in get_tcp_listeners():
        info = get_port_process_info(listener["pid"], cache)
        rows.append({"port": listener["port"], "pid": info["pid"], "name": info["name"], "app": info["label"] or None, "address": listener["address"]})
    if filter_:
        f = filter_.lower()
        rows = [r for r in rows if f in (r["name"] or "").lower() or f in (r["app"] or "").lower() or str(r["port"]) == filter_]
    ui.write_log("Puertos TCP en escucha{}".format(" (filtro: {})".format(filter_) if filter_ else ""), "Step")
    if not rows:
        ui.write_log("Ninguno.", "Warn")
        return []
    widths = (7, 7, 20, 14)
    print("  {:<{}} {:<{}} {:<{}} {:<{}} Direccion".format("Puerto", widths[0], "PID", widths[1], "Proceso", widths[2], "App", widths[3]))
    for r in rows:
        print("  {:<{}} {:<{}} {:<{}} {:<{}} {}".format(
            r["port"], widths[0], r["pid"], widths[1], r["name"], widths[2], r["app"] or "", widths[3], r["address"]
        ))
    return rows


def stop_port_owner(ports: Optional[List[int]], force: bool = False) -> List[dict]:
    if not ports:
        raise UsageError("Falta el puerto (-Port 8080).")
    failed: List[str] = []
    killed: List[dict] = []
    for p in ports:
        pids = sorted({listener["pid"] for listener in get_tcp_listeners([p])})
        if not pids:
            ui.write_log("Puerto {} ya esta libre.".format(p), "Ok")
            continue
        for pid in pids:
            info = get_port_process_info(pid)
            desc = "{} (PID {}){}".format(info["name"], pid, " - {}".format(info["label"]) if info["label"] else "")
            if info["protected"]:
                failed.append("{} ({} es del sistema)".format(p, desc))
                ui.write_log("No se mata {}: es un proceso del sistema.".format(desc), "Error")
                continue
            if runtime.dry_run:
                ui.write_log("[DRY-RUN] Se mataria {} que usa el puerto {}".format(desc, p))
                continue
            if not force and runtime.non_interactive:
                raise UsageError("Port Kill en modo no interactivo requiere -Force para matar {} (puerto {}).".format(desc, p))
            if not force:
                answer = input("Matar {} que usa el puerto {}? (s/N) ".format(desc, p))
                if not answer.strip().lower() in ("s", "si", "y", "yes"):
                    ui.write_log("Cancelado.", "Warn")
                    continue
            r = run_native("taskkill", ["/PID", str(pid), "/F"], allow_failure=True)
            if r.exit_code == 0:
                killed.append({"port": p, "pid": pid, "name": info["name"], "app": info["label"] or None})
            else:
                failed.append("{} ({}: {})".format(p, desc, " | ".join(r.output[-3:]) or "taskkill fallo"))
        if runtime.dry_run:
            continue
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline and get_tcp_listeners([p]):
            time.sleep(0.3)
        if not get_tcp_listeners([p]):
            ui.write_log("Puerto {} liberado.".format(p), "Ok")
        elif not any(f.startswith("{} ".format(p)) for f in failed):
            ui.write_log("El puerto {} sigue ocupado (otro proceso lo tomo o se cancelo).".format(p), "Warn")
    if failed:
        raise Exception("No se pudo liberar: {}".format("; ".join(failed)))
    return killed


def _port_param() -> Param:
    return Param("Port", type="string[]", required=True, help="Puerto(s): 8080 o 8080,9092")


register_command(
    Command(
        name="Port",
        help="Puertos TCP: quien usa un puerto, liberarlo y listar",
        group="Utilidades",
        actions=[
            Action(
                name="Who", help="Proceso que escucha en cada puerto (PID, ejecutable, comando, app)",
                params=[_port_param()],
                run=lambda p, ctx: show_port_owner(to_port_list(p.get("Port") or [])),
            ),
            Action(
                name="List", help="Puertos TCP en escucha",
                params=[Param("Filter", help="Filtra por proceso, app o puerto")],
                run=lambda p, ctx: show_tcp_listeners(p.get("Filter")),
            ),
            Action(
                name="Kill", help="Mata el proceso que usa el puerto y espera a que se libere", effect="write",
                params=[_port_param(), Param("Force", type="switch", help="Sin confirmacion (obligatorio en modo no interactivo)")],
                run=lambda p, ctx: stop_port_owner(to_port_list(p.get("Port") or []), bool(p.get("Force"))),
            ),
        ],
    )
)
