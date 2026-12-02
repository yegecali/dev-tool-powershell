"""Arranque/parada de servicios (Kafka, H2, Redis, Jars): oculto con log o en ventana, espera a que
respondan y adjunta el final del log si fallan. Equivalente a lib/services/ServiceProcess.ps1 +
lib/services/ServiceState.ps1.
"""

import json
import os
import socket
import subprocess
import time
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Callable, List, Optional

from devtool.core import runtime, steps, ui
from devtool.core.log import add_log_line
from devtool.core.process_run import format_command_line, write_command_end, write_command_start

CREATE_NO_WINDOW = 0x08000000
CREATE_NEW_CONSOLE = 0x00000010
DETACHED_PROCESS = 0x00000008


def test_tcp_port(host: str, port: int, timeout: float = 1.0) -> bool:
    try:
        with socket.create_connection((host, port), timeout=timeout):
            return True
    except OSError:
        return False


def wait_tcp_port(host: str, port: int, timeout_seconds: int) -> bool:
    deadline = time.monotonic() + timeout_seconds
    while time.monotonic() < deadline:
        if test_tcp_port(host, port):
            return True
        time.sleep(0.5)
    return False


def get_service_run_dir() -> str:
    directory = os.path.join(os.environ.get("LOCALAPPDATA", os.path.expanduser("~")), "dev-tool", "services")
    os.makedirs(directory, exist_ok=True)
    return directory


def resolve_service_window_mode(mode: Optional[str]) -> str:
    if mode == "hidden":
        return "hidden"
    if mode == "visible":
        return "visible"
    return "hidden" if runtime.non_interactive else "visible"


def get_service_log_path(name: str) -> str:
    return os.path.join(get_service_run_dir(), "{}.log".format(name))


def get_service_log_tail(name: str, lines: int = 30) -> List[str]:
    log = get_service_log_path(name)
    if not os.path.isfile(log):
        return []
    with open(log, "r", encoding="utf-8", errors="replace") as fh:
        content = fh.read().splitlines()
    return content[-lines:] if lines else content


@dataclass
class ManagedServiceState:
    name: str
    pid: int
    mode: str
    started_at: str
    command: str
    log: Optional[str]
    alive: bool
    state_file: str


def _state_file(name: str) -> str:
    return os.path.join(get_service_run_dir(), "{}.json".format(name))


def _process_start_time(pid: int) -> Optional[float]:
    """Hora de inicio del proceso (epoch) via WMI/ctypes; None si no se puede saber."""
    try:
        import ctypes
        from ctypes import wintypes

        PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
        handle = ctypes.windll.kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, pid)
        if not handle:
            return None
        try:
            creation = wintypes.FILETIME()
            exit_t = wintypes.FILETIME()
            kernel_t = wintypes.FILETIME()
            user_t = wintypes.FILETIME()
            ok = ctypes.windll.kernel32.GetProcessTimes(
                handle, ctypes.byref(creation), ctypes.byref(exit_t), ctypes.byref(kernel_t), ctypes.byref(user_t)
            )
            if not ok:
                return None
            ticks = (creation.dwHighDateTime << 32) | creation.dwLowDateTime
            # FILETIME: intervalos de 100ns desde 1601-01-01
            return ticks / 10_000_000 - 11644473600
        finally:
            ctypes.windll.kernel32.CloseHandle(handle)
    except Exception:
        return None


def _pid_alive(pid: int) -> bool:
    return _process_start_time(pid) is not None


def get_managed_service_state(name: str) -> Optional[ManagedServiceState]:
    path = _state_file(name)
    if not os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as fh:
            s = json.load(fh)
    except (OSError, json.JSONDecodeError):
        return None
    pid = int(s.get("pid", 0))
    alive = False
    start = _process_start_time(pid)
    if start is not None:
        try:
            saved = datetime.fromisoformat(s["startedAt"]).timestamp()
            alive = abs(start - saved) < 5
        except Exception:
            alive = True
    mode = s.get("mode")
    return ManagedServiceState(
        name=name, pid=pid, mode=mode, started_at=s.get("startedAt"), command=s.get("command"),
        log=get_service_log_path(name) if mode == "hidden" else None, alive=alive, state_file=path,
    )


def save_managed_service_state(name: str, pid: int, mode: str, command: str) -> None:
    state = {
        "name": name, "pid": pid, "mode": mode,
        "startedAt": datetime.now(timezone.utc).astimezone().isoformat(), "command": command,
    }
    with open(_state_file(name), "w", encoding="utf-8") as fh:
        json.dump(state, fh)


def remove_managed_service_state(name: str) -> None:
    try:
        os.remove(_state_file(name))
    except OSError:
        pass


def get_managed_service_info(name: str) -> dict:
    s = get_managed_service_state(name)
    if not s:
        return {"name": name, "managed": False}
    return {"name": name, "managed": True, "alive": s.alive, "pid": s.pid, "mode": s.mode, "startedAt": s.started_at, "log": s.log}


def show_managed_service_log(name: str, lines: int = 60) -> List[str]:
    log = get_service_log_path(name)
    if not os.path.isfile(log):
        ui.write_log(
            "No hay log de {} (solo existe si se levanto en modo oculto: window = hidden, o en modo no interactivo).".format(name),
            "Warn",
        )
        return []
    ui.write_log("Log de {}: {}".format(name, log), "Step")
    tail = get_service_log_tail(name, lines)
    for line in tail:
        print(line)
    return tail


class _FakeProcess:
    """Lo que Start-ManagedService devuelve en PowerShell (un objeto Process); aqui solo lo esencial."""

    def __init__(self, pid: int, popen: Optional[subprocess.Popen] = None):
        self.pid = pid
        self._popen = popen

    @property
    def has_exited(self) -> bool:
        if self._popen is None:
            return not _pid_alive(self.pid)
        return self._popen.poll() is not None

    @property
    def exit_code(self) -> Optional[int]:
        if self._popen is None:
            return None
        return self._popen.returncode


def start_managed_service(
    name: str, file_path: str, argument_list: Optional[List[str]] = None, working_directory: Optional[str] = None,
    window_mode: str = "auto", title: Optional[str] = None, batch: bool = False,
) -> _FakeProcess:
    """Arranca un servicio. batch=True: el ejecutable es un .bat/.cmd (necesita cmd.exe)."""
    argument_list = list(argument_list or [])
    mode = resolve_service_window_mode(window_mode)
    display = format_command_line(file_path, argument_list)
    title = title or name

    if mode == "hidden":
        log = get_service_log_path(name)
        with open(log, "w", encoding="utf-8") as fh:
            fh.write("===== {} {}\n".format(time.strftime("%Y-%m-%d %H:%M:%S"), display))
        write_command_start("Launch", "[{}, oculto] {}  >>  {}".format(title, display, log))
        log_fh = open(log, "a", encoding="utf-8")
        popen = subprocess.Popen(
            [file_path, *argument_list], cwd=working_directory, stdout=log_fh, stderr=subprocess.STDOUT,
            creationflags=CREATE_NO_WINDOW,
        )
        proc = _FakeProcess(popen.pid, popen)
    elif batch:
        write_command_start("Launch", "[{}] {}".format(title, display))
        inner = " ".join([_quote(file_path)] + [_quote(a) for a in argument_list])
        popen = subprocess.Popen(
            ["cmd.exe", "/k", "title {} && {}".format(title, inner)], cwd=working_directory,
            creationflags=CREATE_NEW_CONSOLE,
        )
        proc = _FakeProcess(popen.pid, popen)
    else:
        write_command_start("Launch", "[{}] {}".format(title, display))
        popen = subprocess.Popen(
            [file_path, *argument_list], cwd=working_directory, creationflags=CREATE_NEW_CONSOLE,
        )
        proc = _FakeProcess(popen.pid, popen)

    save_managed_service_state(name, proc.pid, mode, display)
    add_log_line("        -> PID {} ({})".format(proc.pid, mode))
    if not runtime.quiet:
        where = "sin ventana, log: {}".format(get_service_log_path(name)) if mode == "hidden" else "ventana nueva"
        print("      {} PID {} ({})".format(ui.get_icon("Ok"), proc.pid, where))
    return proc


def _quote(value: str) -> str:
    value = str(value)
    if value.startswith('"') and value.endswith('"'):
        return value
    if not value or any(c in value for c in " &|<>^()"):
        return '"{}"'.format(value)
    return value


def wait_managed_service(name: str, process: Optional[_FakeProcess], ready: Callable[[], bool], timeout_seconds: int, label: str) -> None:
    deadline = time.monotonic() + timeout_seconds
    while time.monotonic() < deadline:
        if ready():
            return
        if process is not None and process.has_exited:
            tail = get_service_log_tail(name, 40)
            steps.last_failure = _last_failure(label + " (proceso terminado)", process.exit_code if process.exit_code is not None else -1, tail)
            where = " Ultimas lineas en el log: {}".format(get_service_log_path(name)) if tail else " Revisa su ventana."
            raise Exception("{} termino al arrancar (exit {}).{}".format(label, process.exit_code, where))
        time.sleep(0.5)
    tail = get_service_log_tail(name, 40)
    if tail:
        steps.last_failure = _last_failure(label + " (sin respuesta)", -1, tail)
    where = " Log: {}".format(get_service_log_path(name)) if tail else " Revisa su ventana."
    raise Exception("{} no respondio en {}s.{}".format(label, timeout_seconds, where))


def _last_failure(command: str, exit_code: int, output: List[str]):
    from devtool.core.process_run import LastFailure

    return LastFailure(command=command, exit_code=exit_code, output=output)


def stop_managed_service(name: str, fallback: Optional[Callable[[], None]] = None) -> bool:
    state = get_managed_service_state(name)
    if state and state.alive:
        if runtime.dry_run:
            ui.write_log("[DRY-RUN] Se detendria {} (PID {})".format(name, state.pid))
            return True
        from devtool.core.process_run import run_native

        res = run_native("taskkill.exe", ["/PID", str(state.pid), "/T", "/F"], allow_failure=True)
        remove_managed_service_state(name)
        if res.exit_code == 0:
            ui.write_log("{} detenido (PID {}).".format(name, state.pid), "Ok")
            return True
        ui.write_log("taskkill no pudo detener {} (PID {}); se intenta por linea de comandos.".format(name, state.pid), "Warn")
    elif state:
        remove_managed_service_state(name)
    if fallback:
        fallback()
        return True
    return False


def start_detached(file_path: str, argument_list: Optional[List[str]] = None, working_directory: Optional[str] = None, title: Optional[str] = None):
    argument_list = list(argument_list or [])
    label = "[{}] ".format(title) if title else ""
    write_command_start("Launch", "{}{}".format(label, format_command_line(file_path, argument_list)))
    popen = subprocess.Popen([file_path, *argument_list], cwd=working_directory, creationflags=CREATE_NEW_CONSOLE)
    add_log_line("        -> PID {}".format(popen.pid))
    if not runtime.quiet:
        print("      {} ventana nueva (PID {})".format(ui.get_icon("Ok"), popen.pid))
    return popen


def start_console_window(title: str, file_path: str, argument_list: Optional[List[str]] = None, working_directory: Optional[str] = None):
    argument_list = list(argument_list or [])
    write_command_start("Launch", "[{}] {}".format(title, format_command_line(file_path, argument_list)))
    inner = " ".join([_quote(file_path)] + [_quote(a) for a in argument_list])
    popen = subprocess.Popen(["cmd.exe", "/k", "title {} && {}".format(title, inner)], cwd=working_directory, creationflags=CREATE_NEW_CONSOLE)
    add_log_line("        -> PID {}".format(popen.pid))
    if not runtime.quiet:
        print("      {} ventana nueva (PID {})".format(ui.get_icon("Ok"), popen.pid))
    return popen
