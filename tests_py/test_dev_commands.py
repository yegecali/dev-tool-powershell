"""Install/Uninstall (solo -DryRun: nunca se toca el PATH real del usuario desde un test), Logs,
Dev Test/Lint. Equivalente conceptual a partes de Cli.Tests.ps1/Common.Tests.ps1."""
import pytest

from tests_py.conftest import run_cli_json


@pytest.mark.integration  # asume que esta maquina ya tiene dev-tool en el PATH del usuario
def test_install_dry_run_does_not_change_real_path():
    result, data = run_cli_json("Install", "-DryRun")
    assert result.returncode == 0
    assert data["dryRun"] is True
    assert data["data"]["inPath"] is True  # ya esta en el PATH en esta maquina (ver MIGRATION_PYTHON.md)


def test_uninstall_dry_run_reports_without_changing_path():
    result, data = run_cli_json("Uninstall", "-DryRun")
    assert result.returncode == 0
    assert data["dryRun"] is True
    assert "path" in data["data"]


def test_logs_returns_tail_of_todays_log():
    # Primero generamos al menos una linea de log con una invocacion cualquiera.
    run_cli_json("Util", "Hash", "-Text", "x")
    result, data = run_cli_json("Logs", "-Lines", "5")
    assert result.returncode == 0
    assert isinstance(data["data"], list)
    assert len(data["data"]) <= 5


def test_dev_test_runs_real_pytest_subset():
    # Meta: Dev Test corre pytest sobre tests_py/ de verdad. Se filtra a un modulo rapido para no
    # recursar la suite completa dentro de si misma en cada corrida.
    result, data = run_cli_json("Dev", "Test", "-Filter", "test_util_hash_json_exit0_and_data")
    assert result.returncode == 0
    summary = data["data"]
    assert summary["total"] >= 1
    assert summary["failed"] == 0


def test_dev_test_reports_failures_without_crashing(tmp_path, monkeypatch):
    # Un filtro que no matchea ningun test: pytest devuelve "no tests ran" (exit 5), que Dev Test
    # debe tratar como fallo controlado (ErrorWithData), no como excepcion sin manejar.
    result, data = run_cli_json("Dev", "Test", "-Filter", "no_existe_este_test_xyz")
    assert result.returncode == 1
    assert data["error"] is not None


def test_dev_lint_runs_against_own_devtool_package():
    result, data = run_cli_json("Dev", "Lint")
    assert result.returncode == 0
    assert data["data"]["files"] > 0
    assert data["data"]["errors"] == 0


def test_dev_lint_path_param_targets_single_file(repo_root):
    target = repo_root / "devtool" / "utils" / "hash_util.py"
    result, data = run_cli_json("Dev", "Lint", "-Path", str(target))
    assert result.returncode == 0
    assert data["data"]["files"] == 1
