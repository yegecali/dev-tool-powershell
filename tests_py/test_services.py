"""Tests de Redis/Kafka/H2/Jars (devtool/*_service.py, devtool/commands/*_commands.py).

Equivalente a lib/services/*.ps1. Esta es una maquina Windows real con Redis, Kafka y H2
configurados en config/*.json con binarios reales en disco (ver C:\\binarios): se prueban
Start/Status/Stop de verdad contra esos binarios, no con mocks. jars.json apunta a un
akhq.jar que NO existe en esta maquina, asi que Jar solo se prueba con lo que no necesita
el binario (List, el error claro de "no existe el jar").

Cada test que levanta un servicio lo detiene siempre (finally), para no dejar nada corriendo.
"""

import os
import socket

import pytest

from tests_py.conftest import run_cli_json, skip_if_missing

pytestmark = pytest.mark.integration  # necesita Redis/Kafka/H2 reales instalados en esta maquina


def _kafka_log_dir_failed() -> bool:
    log_path = os.path.join(os.environ.get("LOCALAPPDATA", ""), "dev-tool", "services", "kafka-logs", "server.log")
    if not os.path.isfile(log_path):
        return False
    with open(log_path, "r", encoding="utf-8", errors="replace") as fh:
        tail = fh.readlines()[-200:]
    return any("Shutdown broker because all log dirs" in line for line in tail)


def _port_free(port: int) -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.settimeout(1)
        try:
            s.connect(("127.0.0.1", port))
            return False
        except OSError:
            return True


class TestRedis:
    def test_status_shape(self):
        _, data = run_cli_json("Redis", "Status")
        assert set(data["data"].keys()) >= {"running", "host", "port", "ping", "binary", "binaryExists", "service"}
        skip_if_missing(data["data"], "binaryExists", "redis-server no esta en C:\\binarios en esta maquina")

    def test_start_stop_real(self):
        _, status = run_cli_json("Redis", "Status")
        skip_if_missing(status["data"], "binaryExists", "redis-server no esta en C:\\binarios en esta maquina")
        try:
            _, started = run_cli_json("Redis", "Start")
            assert started["ok"] is True, started
            assert started["data"]["running"] is True
            assert started["data"]["ping"] == "PONG"
            assert not _port_free(6379)
        finally:
            _, stopped = run_cli_json("Redis", "Stop")
            assert stopped["ok"] is True, stopped
        assert _port_free(6379)

    def test_cli_fails_non_interactive(self):
        _, data = run_cli_json("Redis", "Cli")
        assert data["ok"] is False
        assert data["exitCode"] == 2
        assert "persona" in data["error"]["message"]


class TestKafka:
    def test_status_shape(self):
        _, data = run_cli_json("Kafka", "Status")
        assert set(data["data"].keys()) >= {"running", "bootstrap", "mode", "home", "homeExists", "serverConfig", "service"}
        skip_if_missing(data["data"], "homeExists", "Kafka no esta en C:\\binarios en esta maquina")

    @pytest.mark.slow
    def test_start_create_produce_consume_stop_real(self):
        _, status = run_cli_json("Kafka", "Status")
        skip_if_missing(status["data"], "homeExists", "Kafka no esta en C:\\binarios en esta maquina")
        # Puede fallar de forma intermitente por un problema de Kafka-en-Windows ajeno a devtool: el
        # LogCleaner intenta renombrar/borrar segmentos de "__consumer_offsets" mientras Windows todavia
        # tiene el archivo abierto (bloqueo NTFS), lo que tira el log dir como "failed" y apaga el broker
        # entero (mismo bug de familia que KAFKA-1194, documentado para Kafka DeleteTopic, pero aqui
        # disparado por la limpieza periodica de __consumer_offsets, no por un borrado). No es un bug del
        # port a Python: pasa igual con el broker real, sin relacion con como dev-tool lo invoca.
        # Ver MIGRATION_PYTHON.md.
        try:
            _, started = run_cli_json("Kafka", "Start")
            assert started["ok"] is True, started
            assert started["data"]["running"] is True

            _, created = run_cli_json("Kafka", "CreateTopic", "-Topic", "devtool-pytest", "-Partitions", "1")
            assert created["ok"] is True, created

            _, listed = run_cli_json("Kafka", "ListTopics")
            assert "devtool-pytest" in listed["data"]

            _, produced = run_cli_json("Kafka", "Produce", "-Topic", "devtool-pytest", "-Message", "hola-pytest")
            assert produced["ok"] is True, produced
            assert produced["data"] == {"topic": "devtool-pytest", "sent": 1}

            _, consumed = run_cli_json("Kafka", "Consume", "-Topic", "devtool-pytest", "-FromBeginning", "-MaxMessages", "1")
            assert consumed["ok"] is True, consumed
            assert consumed["data"][0]["value"] == "hola-pytest"
        except (AssertionError, IndexError):
            if _kafka_log_dir_failed():
                pytest.xfail("Kafka (en Windows) tiro el log dir por bloqueo NTFS durante la limpieza de "
                              "__consumer_offsets; broker caido, no es un bug de devtool (ver comentario arriba).")
            raise
        finally:
            run_cli_json("Kafka", "Stop")


class TestH2:
    def test_status_shape(self):
        _, data = run_cli_json("H2", "Status")
        assert data["data"]["jar"] is not None
        assert data["data"]["java"] is not None

    def test_start_query_stop_real(self):
        _, status = run_cli_json("H2", "Status")
        if not status["data"]["jar"] or not status["data"]["java"]:
            pytest.skip("H2 jar o Java no estan configurados/presentes en esta maquina")
        try:
            _, started = run_cli_json("H2", "Start")
            assert started["ok"] is True, started
            assert started["data"]["running"] is True
            assert started["data"]["webRunning"] is True

            _, tables = run_cli_json("H2", "Tables", "-Database", "demo")
            assert tables["ok"] is True, tables
            assert any(t["TABLE_NAME"] == "CLIENTE" for t in tables["data"])

            _, query = run_cli_json("H2", "Query", "-Database", "demo", "-Sql", "SELECT 1 AS X")
            assert query["ok"] is True, query
            assert query["data"] == [{"X": "1"}]
        finally:
            run_cli_json("H2", "Stop")
        assert _port_free(9192)

    def test_shell_fails_non_interactive(self):
        _, data = run_cli_json("H2", "Shell")
        assert data["ok"] is False
        assert data["exitCode"] == 2
        assert "persona" in data["error"]["message"]

    def test_query_dry_run_does_not_execute_writes(self):
        _, data = run_cli_json("H2", "Query", "-Database", "demo", "-Sql", "DELETE FROM cliente", "-DryRun")
        assert data["ok"] is True
        assert data["data"] is None

    def test_query_dry_run_blocks_with_clause_write(self):
        # "WITH x AS (...) INSERT ..." modifica datos aunque empiece con WITH (ver MIGRATION_PYTHON.md /
        # devtool/services/h2.py): -DryRun no debe dejarlo pasar solo por el prefijo.
        sql = "WITH x AS (SELECT 1) INSERT INTO cliente SELECT * FROM x"
        _, data = run_cli_json("H2", "Query", "-Database", "demo", "-Sql", sql, "-DryRun")
        assert data["ok"] is True
        assert data["data"] is None

    def test_query_dry_run_allows_plain_with_select(self):
        _, status = run_cli_json("H2", "Status")
        if not status["data"]["jar"] or not status["data"]["java"]:
            pytest.skip("H2 jar o Java no estan configurados/presentes en esta maquina")
        try:
            _, started = run_cli_json("H2", "Start")
            assert started["ok"] is True, started
            sql = "WITH x AS (SELECT 1 AS Y) SELECT * FROM x"
            _, data = run_cli_json("H2", "Query", "-Database", "demo", "-Sql", sql, "-DryRun")
            assert data["ok"] is True
            assert data["data"] is not None
        finally:
            run_cli_json("H2", "Stop")


class TestJars:
    def test_list(self):
        _, data = run_cli_json("Jar", "List")
        assert data["data"] == [{"name": "akhq", "jar": "C:\\binarios\\akhq.jar", "port": 8080, "url": "http://localhost:8080"}]

    def test_start_missing_jar_is_clear_error(self):
        _, data = run_cli_json("Jar", "Start")
        assert data["ok"] is False
        assert data["exitCode"] == 1
        assert "No existe el jar" in data["error"]["message"]

    def test_status_single_app_no_name_needed(self):
        _, data = run_cli_json("Jar", "Status")
        assert data["data"][0]["name"] == "akhq"
        assert data["data"][0]["running"] is False
