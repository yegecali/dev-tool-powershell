"""Mirrors tests/Cli.Tests.ps1: end-to-end invocations of dev-tool.py as a subprocess, exactly
how AGENTS.md says an agent should call it."""
from tests_py.conftest import run_cli, run_cli_json


def test_util_hash_json_exit0_and_data():
    result, data = run_cli_json("Util", "Hash", "-Text", "hola")
    assert result.returncode == 0
    assert data["ok"] is True
    assert data["data"] == "b221d9dbb083a7f33428d7c2a3c3198ae925614d70210e28716ccaa7cd4ddb79"
    assert data["nonInteractive"] is True
    assert data["steps"][0]["status"] == "ok"


def test_result_file_also_marks_non_interactive(tmp_path):
    result_file = tmp_path / "r.json"
    result = run_cli("Util", "B64Encode", "-Text", "hola", "-ResultFile", str(result_file))
    assert result.returncode == 0
    import json

    saved = json.loads(result_file.read_text(encoding="utf-8"))
    assert saved["nonInteractive"] is True


def test_param_error_is_usage_exit2():
    result, data = run_cli_json("Util", "Hash", "-Algorithm", "Foo")
    assert result.returncode == 2
    assert data["error"]["kind"] == "usage"
    assert "Permitidos" in data["error"]["message"]


def test_no_command_or_action_exit2_no_menu():
    result, _data = run_cli_json()
    assert result.returncode == 2


def test_help_json_returns_catalog():
    result, data = run_cli_json("Help")
    assert result.returncode == 0
    names = [c["name"] for c in data["data"]["commands"]]
    assert "Util" in names
    util_cmd = next(c for c in data["data"]["commands"] if c["name"] == "Util")
    action_names = [a["name"] for a in util_cmd["actions"]]
    assert "Jwt" in action_names


def test_comma_lists_arrive_correctly_via_file():
    result, data = run_cli_json("Port", "Who", "-Port", "18093,18094")
    assert result.returncode == 0
    ports = [row["port"] for row in data["data"]]
    assert ports == [18093, 18094]


def test_secrets_are_hidden_in_logged_command():
    result, data = run_cli_json("Util", "Hash", "-Text", "x", "-Key", "supersecreto")
    assert "supersecreto" not in data["command"]
    assert "-Key ****" in data["command"]


def test_jwt_text_param_shortened_in_logged_command():
    result, data = run_cli_json("Util", "Jwt", "-Text", "notarealtoken")
    # error (malformed), but the command text should still shorten -Text for Jwt
    assert "notarealtoken" not in data["command"]
    assert "chars)" in data["command"]
