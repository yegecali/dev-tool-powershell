"""Copilot Install/Status/Uninstall: Install/Uninstall probados contra un directorio temporal
(nunca el repo real); Status es read-only, se prueba tambien contra el repo real."""
import json

from tests_py.conftest import run_cli_json


def test_copilot_install_creates_files_in_tmp_project(tmp_path):
    result, data = run_cli_json("Copilot", "Install", "-Path", str(tmp_path))
    assert result.returncode == 0
    files = data["data"]["files"]
    assert len(files) > 0
    assert all(f["status"] in ("creado",) for f in files)
    manifest = tmp_path / ".github" / "dev-tool-copilot.json"
    assert manifest.is_file()
    kinds = {f["kind"] for f in files}
    assert kinds == {"instructions", "agents", "prompts", "skills"}


def test_copilot_install_idempotent_no_changes_second_time(tmp_path):
    run_cli_json("Copilot", "Install", "-Path", str(tmp_path))
    _, data = run_cli_json("Copilot", "Install", "-Path", str(tmp_path))
    assert all(f["status"] == "sin cambios" for f in data["data"]["files"])


def test_copilot_install_only_filters_kind(tmp_path):
    _, data = run_cli_json("Copilot", "Install", "-Path", str(tmp_path), "-Only", "skills")
    kinds = {f["kind"] for f in data["data"]["files"]}
    assert kinds == {"skills"}


def test_copilot_status_reports_not_installed(tmp_path):
    _, data = run_cli_json("Copilot", "Status", "-Path", str(tmp_path))
    assert data["data"]["installed"] is False
    assert all(f["status"] == "no instalado" for f in data["data"]["files"])


def test_copilot_status_after_install_reports_al_dia(tmp_path):
    run_cli_json("Copilot", "Install", "-Path", str(tmp_path))
    _, data = run_cli_json("Copilot", "Status", "-Path", str(tmp_path))
    assert data["data"]["installed"] is True
    assert all(f["status"] == "al dia" for f in data["data"]["files"])


def test_copilot_uninstall_removes_installed_files(tmp_path):
    run_cli_json("Copilot", "Install", "-Path", str(tmp_path))
    result, data = run_cli_json("Copilot", "Uninstall", "-Path", str(tmp_path))
    assert result.returncode == 0
    assert all(f["status"] in ("eliminado",) for f in data["data"])
    assert not (tmp_path / ".github" / "dev-tool-copilot.json").exists()


def test_copilot_uninstall_preserves_user_modified_file_without_force(tmp_path):
    run_cli_json("Copilot", "Install", "-Path", str(tmp_path))
    instr = tmp_path / ".github" / "instructions" / "dev-tool.instructions.md"
    instr.write_text(instr.read_text(encoding="utf-8") + "\n-- modificado --", encoding="utf-8")
    _, data = run_cli_json("Copilot", "Uninstall", "-Path", str(tmp_path))
    row = next(f for f in data["data"] if "dev-tool.instructions.md" in f["file"])
    assert "se conserva" in row["status"]
    assert instr.exists()


def test_copilot_status_real_repo_readonly_does_not_crash(repo_root):
    result, data = run_cli_json("Copilot", "Status", "-Path", str(repo_root))
    assert result.returncode == 0
    assert data["data"]["project"] == str(repo_root)
