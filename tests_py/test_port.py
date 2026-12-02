"""Port Who/List/Kill against real sockets (this IS Windows, unlike the mocked coverage noted
in MIGRATION_PYTHON.md). Binds a real listening socket and expects the real tasklist/netstat
output to show it."""
import socket
import time

import pytest

from devtool.core.config import to_port_list
from devtool.core.errors import UsageError
from devtool.utils.ports import get_tcp_listeners, tasklist_names
from tests_py.conftest import run_cli_json


@pytest.fixture
def listening_socket():
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.bind(("127.0.0.1", 0))
    s.listen(1)
    port = s.getsockname()[1]
    yield port
    s.close()


def test_to_port_list_splits_commas():
    assert to_port_list(["8080,9092"]) == [8080, 9092]


def test_to_port_list_rejects_out_of_range():
    with pytest.raises(UsageError):
        to_port_list(["99999"])


def test_to_port_list_does_not_merge_into_one_number():
    assert 80809092 not in to_port_list(["8080,9092"])


def test_real_listening_port_is_detected(listening_socket):
    listeners = get_tcp_listeners([listening_socket])
    assert listeners, "netstat no detecto el socket real que abrimos en el puerto {}".format(listening_socket)
    pids = {listener["pid"] for listener in listeners}
    names = tasklist_names()
    detected_names = {names.get(pid, "?") for pid in pids}
    assert any("python" in n.lower() for n in detected_names), detected_names


def test_free_port_has_no_listener():
    # Grab an ephemeral port, then release it immediately: very likely free right after.
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    time.sleep(0.2)
    assert get_tcp_listeners([port]) == []


def test_port_kill_without_force_in_cli_is_usage_error(listening_socket):
    result, data = run_cli_json("Port", "Kill", "-Port", listening_socket)
    assert result.returncode == 2
    assert data["error"]["kind"] == "usage"
    assert "-Force" in data["error"]["message"]
