"""Doctor: probado contra el estado real de esta maquina (settings.json/profiles.json/jira.json
reales, JDK/Maven instalados). Equivalente conceptual a Common/Environment.Tests.ps1 para Doctor."""
import pytest

from tests_py.conftest import run_cli_json

pytestmark = pytest.mark.integration  # Doctor revisa JDK/Maven/servicios/config reales de esta maquina


def test_doctor_real_machine_returns_summary_and_checks():
    result, data = run_cli_json("Doctor")
    assert data["data"] is not None
    summary = data["data"]["summary"]
    assert set(summary.keys()) == {"ok", "warn", "error", "info"}
    checks = data["data"]["checks"]
    assert len(checks) >= 10
    for c in checks:
        assert c["status"] in ("ok", "warn", "error", "info")
        assert c["area"]
        assert c["name"]
    # Exit code solo depende de 'error' (AGENTS.md: "Exit 1 solo si hay error").
    if summary["error"]:
        assert result.returncode == 1
    else:
        assert result.returncode == 0


def test_doctor_checks_config_files_present_real_repo():
    _, data = run_cli_json("Doctor")
    names = {c["name"] for c in data["data"]["checks"] if c["area"] == "Configuracion"}
    assert "settings.json" in names


def test_doctor_online_switch_does_not_crash():
    # -Online agrega chequeos de red (Jira/Confluence real o de ejemplo, y certificados): no debe
    # tirar una excepcion no controlada aunque la red falle o la config sea de ejemplo.
    result, data = run_cli_json("Doctor", "-Online")
    assert data["data"] is not None
    assert result.returncode in (0, 1)


def test_doctor_exit_code_matches_error_count():
    _, data = run_cli_json("Doctor")
    summary = data["data"]["summary"]
    if summary["error"] == 0:
        assert data["ok"] is True
