"""Tests for devtool/commands/config_commands.py (Config Validate/Paths), equivalent to
lib/diagnostics/ConfigValidate.ps1 + ConfigSchema.ps1. Uses the real schemas in config/schemas/
against disposable temp config files, never the repo's own config/*.json."""
import json

import pytest

from devtool.diagnostics import config_schema
from tests_py.conftest import run_cli_json


# ---- unit tests against devtool.config_schema directly -------------------------------------------

def test_schema_ok_no_issues():
    schema = {"type": "object", "required": ["domains"], "properties": {"domains": {"type": "array"}}}
    issues = []
    config_schema.test_json_against_schema({"domains": []}, schema, "$", issues)
    assert issues == []


def test_schema_missing_required_key():
    schema = {"type": "object", "required": ["domains"], "properties": {"domains": {"type": "array"}}}
    issues = []
    config_schema.test_json_against_schema({}, schema, "$", issues)
    assert len(issues) == 1
    assert issues[0]["level"] == "error"
    assert "domains" in issues[0]["message"]


def test_schema_unknown_key_is_warning_not_error():
    schema = {"type": "object", "additionalProperties": False, "properties": {"a": {"type": "string"}}}
    issues = []
    config_schema.test_json_against_schema({"a": "x", "bootstrapServr": "oops"}, schema, "$", issues)
    assert len(issues) == 1
    assert issues[0]["level"] == "warning"
    assert "bootstrapServr" in issues[0]["message"]


def test_schema_wrong_type_is_error():
    schema = {"type": "object", "properties": {"port": {"type": "integer"}}}
    issues = []
    config_schema.test_json_against_schema({"port": "8080"}, schema, "$", issues)
    assert issues[0]["level"] == "error"
    assert "integer" in issues[0]["message"]


def test_schema_enum_rejects_unlisted_value():
    schema = {"enum": ["a", "b"]}
    issues = []
    config_schema.test_json_against_schema("c", schema, "$.mode", issues)
    assert issues[0]["level"] == "error"
    assert "a, b" in issues[0]["message"]


def test_schema_integer_is_also_valid_number():
    schema = {"type": "number"}
    issues = []
    config_schema.test_json_against_schema(5, schema, "$", issues)
    assert issues == []


# ---- end-to-end CLI tests --------------------------------------------------------------------------

def test_validate_ok_file(tmp_path):
    domains_file = tmp_path / "domains.json"
    domains_file.write_text(json.dumps({"domains": ["nexus.local"]}), encoding="utf-8")

    result, data = run_cli_json("Config", "Validate", "-Name", "domains", "-DomainsPath", str(domains_file))
    assert result.returncode == 0
    assert data["ok"] is True
    row = data["data"][0]
    assert row["name"] == "domains"
    assert row["status"] == "ok"
    assert row["issues"] == []


def test_validate_missing_file(tmp_path):
    missing = tmp_path / "does-not-exist.json"
    result, data = run_cli_json("Config", "Validate", "-Name", "domains", "-DomainsPath", str(missing))
    assert result.returncode == 0  # "missing" no es un error de validacion
    row = data["data"][0]
    assert row["status"] == "missing"
    assert row["issues"] == []


def test_validate_invalid_json(tmp_path):
    bad = tmp_path / "domains.json"
    bad.write_text("{ this is not json", encoding="utf-8")
    result, data = run_cli_json("Config", "Validate", "-Name", "domains", "-DomainsPath", str(bad))
    assert result.returncode == 1
    row = data["data"][0]
    assert row["status"] == "error"
    assert "JSON invalido" in row["issues"][0]["message"]
    assert data["error"]["kind"] == "error"
    assert "domains" in data["error"]["message"]


def test_validate_unknown_key_is_warning_status(tmp_path):
    domains_file = tmp_path / "domains.json"
    domains_file.write_text(json.dumps({"domains": ["nexus.local"], "typoKey": 1}), encoding="utf-8")
    result, data = run_cli_json("Config", "Validate", "-Name", "domains", "-DomainsPath", str(domains_file))
    assert result.returncode == 0  # solo warnings: no es exit 1
    row = data["data"][0]
    assert row["status"] == "warning"
    assert row["issues"][0]["level"] == "warning"
    assert "typoKey" in row["issues"][0]["message"]


def test_validate_missing_required_key_is_error_and_exit1(tmp_path):
    domains_file = tmp_path / "domains.json"
    domains_file.write_text(json.dumps({}), encoding="utf-8")  # falta "domains", requerido
    result, data = run_cli_json("Config", "Validate", "-Name", "domains", "-DomainsPath", str(domains_file))
    assert result.returncode == 1
    row = data["data"][0]
    assert row["status"] == "error"
    assert any(i["level"] == "error" for i in row["issues"])


def test_validate_unknown_name_is_usage_error():
    result, data = run_cli_json("Config", "Validate", "-Name", "nope")
    assert result.returncode == 2
    assert data["error"]["kind"] == "usage"


def test_validate_without_name_checks_all_files(tmp_path):
    domains_file = tmp_path / "domains.json"
    domains_file.write_text(json.dumps({"domains": []}), encoding="utf-8")
    result, data = run_cli_json("Config", "Validate", "-DomainsPath", str(domains_file))
    assert result.returncode == 0
    names = [r["name"] for r in data["data"]]
    assert set(names) == {"settings", "domains", "profiles", "redis", "kafka", "h2", "jars", "jira", "confluence"}


def test_paths_reports_each_file_and_whether_it_exists(tmp_path):
    domains_file = tmp_path / "domains.json"
    domains_file.write_text(json.dumps({"domains": []}), encoding="utf-8")
    result, data = run_cli_json("Config", "Paths", "-DomainsPath", str(domains_file))
    assert result.returncode == 0
    by_name = {r["name"]: r for r in data["data"]}
    assert by_name["domains"]["exists"] is True
    assert by_name["domains"]["file"] == str(domains_file)
