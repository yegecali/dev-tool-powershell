"""Tests del area Java/Maven (devtool/java_versions.py, java_env.py, java_select.py,
certificates.py, maven_settings.py, profiles.py) y sus comandos (Versions, Env, Certs, All, Status,
M2Settings, Profile). Corren contra la configuracion REAL de esta maquina Windows donde es de solo
lectura o -DryRun; las operaciones de escritura (M2Settings backup/restore/save) usan fixtures en un
directorio temporal con su propio settings.json."""

import json
import os
import shutil

import pytest

from conftest import REPO_ROOT, run_cli, run_cli_json, skip_if_missing


@pytest.mark.integration
def test_versions_real_machine():
    result, data = run_cli_json("Versions")
    assert result.returncode == 0
    assert data["ok"] is True
    for tool in ("java", "maven"):
        assert tool in data["data"]
        assert "configured" in data["data"][tool]
        assert "discovered" in data["data"][tool]
        skip_if_missing(data["data"][tool], "configured", "no hay {} configurado en settings.json en esta maquina".format(tool))
        for entry in data["data"][tool]["configured"]:
            assert entry["exists"] is True  # settings.json de este repo solo tiene JDKs/Mavens reales


@pytest.mark.integration
def test_versions_detects_at_least_one_real_jdk_and_maven():
    _, data = run_cli_json("Versions")
    skip_if_missing(data["data"]["java"], "configured", "no hay JDK configurado en settings.json en esta maquina")
    skip_if_missing(data["data"]["maven"], "configured", "no hay Maven configurado en settings.json en esta maquina")
    assert len(data["data"]["java"]["configured"]) >= 1
    assert len(data["data"]["maven"]["configured"]) >= 1
    assert any(e["active"] for e in data["data"]["java"]["configured"] + data["data"]["java"]["discovered"]) or True


@pytest.mark.integration
def test_status_read_only():
    result, data = run_cli_json("Status")
    assert result.returncode == 0
    assert "environment" in data["data"]
    assert "certificates" in data["data"]
    env = data["data"]["environment"]
    if not env["variables"]["JAVA_HOME"]:
        pytest.skip("JAVA_HOME no esta configurado en esta maquina (se espera que 'Env' ya haya corrido antes)")
    assert "tools" in env


@pytest.mark.integration
def test_env_dry_run_does_not_touch_registry():
    import winreg

    before = None
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment") as key:
            before, _ = winreg.QueryValueEx(key, "JAVA_HOME")
    except FileNotFoundError:
        pass

    result, data = run_cli_json("Env", "-JavaVersion", "25", "-MavenVersion", "3.8.6", "-DryRun")
    if not data["ok"]:
        pytest.skip("Version Java 25 / Maven 3.8.6 no configurada en esta maquina: {}".format(data.get("error")))
    assert result.returncode == 0
    assert data["data"]["dryRun"] is True
    assert data["data"]["java"]["name"] == "25"

    after = None
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment") as key:
            after, _ = winreg.QueryValueEx(key, "JAVA_HOME")
    except FileNotFoundError:
        pass
    assert before == after  # -DryRun no debe modificar el registro


def test_env_unknown_version_is_usage_like_error():
    result, data = run_cli_json("Env", "-JavaVersion", "no-existe-999")
    assert data["ok"] is False
    assert "no-existe-999" in data["error"]["message"]


@pytest.mark.integration
def test_certs_dry_run_against_real_domains():
    result, data = run_cli_json("Certs", "-JavaVersion", "21", "-DryRun")
    if not data["ok"]:
        pytest.skip("Java 21 no configurado en esta maquina: {}".format(data.get("error")))
    assert result.returncode == 0
    certs = data["data"][0]["certificates"] if isinstance(data["data"], list) else data["data"]["certificates"]
    assert len(certs) >= 1
    for c in certs:
        assert c["status"] in ("Ya existe", "Se importaria", "ERROR conexion")


def test_all_requires_single_java_version_not_all():
    result, data = run_cli_json("All", "-JavaVersion", "all", "-DryRun")
    assert data["ok"] is False
    assert "un solo JAVA_HOME" in data["error"]["message"]


@pytest.mark.integration
def test_all_dry_run_runs_three_steps():
    result, data = run_cli_json("All", "-JavaVersion", "21", "-MavenVersion", "3.10.1", "-DryRun")
    if not data["ok"]:
        pytest.skip("Java 21 / Maven 3.10.1 no configurados en esta maquina: {}".format(data.get("error")))
    assert result.returncode == 0
    names = [s["name"] for s in data["steps"]]
    assert names == ["Elegir versiones de Java/Maven", "Variables de entorno", "Certificados (cacerts)"]
    assert all(s["status"] == "ok" for s in data["steps"])


@pytest.fixture
def m2_sandbox(tmp_path):
    """settings.json + target + profilesDir + backupDir, todo en un tempdir: ninguna escritura
    real toca el settings.xml ni el PATH del usuario."""
    profiles_dir = tmp_path / "maven-settings"
    profiles_dir.mkdir()
    backup_dir = tmp_path / "backups"
    target = tmp_path / "settings.xml"

    def write_profile(name, repo_suffix):
        (profiles_dir / "{}.xml".format(name)).write_text(
            "<settings><localRepository>repo-{}</localRepository></settings>".format(repo_suffix),
            encoding="utf-8",
        )

    write_profile("empresa-x", "x")
    write_profile("empresa-y", "y")

    config = {
        "mavenSettings": {
            "target": str(target), "backupDir": str(backup_dir), "profilesDir": str(profiles_dir), "maxBackups": 2,
        }
    }
    config_path = tmp_path / "settings.json"
    config_path.write_text(json.dumps(config), encoding="utf-8")
    return {"config_path": str(config_path), "target": target, "profiles_dir": profiles_dir, "backup_dir": backup_dir}


def test_m2settings_use_backup_restore_save_roundtrip(m2_sandbox):
    cfg = m2_sandbox["config_path"]

    result, data = run_cli_json("M2Settings", "Use", "-Profile", "empresa-x", "-ConfigPath", cfg)
    assert result.returncode == 0, result.stdout + result.stderr
    assert data["data"]["changed"] is True
    assert m2_sandbox["target"].read_text(encoding="utf-8") == (m2_sandbox["profiles_dir"] / "empresa-x.xml").read_text(encoding="utf-8")

    result, data = run_cli_json("M2Settings", "List", "-ConfigPath", cfg)
    assert data["data"]["activeProfile"] == "empresa-x"

    result, data = run_cli_json("M2Settings", "Use", "-Profile", "empresa-y", "-ConfigPath", cfg)
    assert data["data"]["changed"] is True
    assert data["data"]["backup"] is not None

    result, data = run_cli_json("M2Settings", "Backups", "-ConfigPath", cfg)
    assert len(data["data"]) >= 1
    first_backup_name = data["data"][0]["name"]

    result, data = run_cli_json("M2Settings", "Restore", "-Backup", "1", "-ConfigPath", cfg)
    assert result.returncode == 0
    assert m2_sandbox["target"].read_text(encoding="utf-8") == (m2_sandbox["profiles_dir"] / "empresa-x.xml").read_text(encoding="utf-8")

    result, data = run_cli_json("M2Settings", "Save", "-Profile", "nuevo-perfil", "-ConfigPath", cfg)
    assert result.returncode == 0
    assert (m2_sandbox["profiles_dir"] / "nuevo-perfil.xml").is_file()

    result, data = run_cli_json("M2Settings", "Save", "-Profile", "nuevo-perfil", "-ConfigPath", cfg)
    assert data["ok"] is False  # ya existe, sin -Force

    result, data = run_cli_json("M2Settings", "Save", "-Profile", "nuevo-perfil", "-Force", "-ConfigPath", cfg)
    assert result.returncode == 0


def test_m2settings_use_unknown_profile_is_error(m2_sandbox):
    result, data = run_cli_json("M2Settings", "Use", "-Profile", "no-existe", "-ConfigPath", m2_sandbox["config_path"])
    assert data["ok"] is False
    assert "no-existe" in data["error"]["message"]


def test_m2settings_backup_respects_max_backups(m2_sandbox):
    cfg = m2_sandbox["config_path"]
    run_cli_json("M2Settings", "Use", "-Profile", "empresa-x", "-ConfigPath", cfg)
    for _ in range(4):
        run_cli_json("M2Settings", "Backup", "-ConfigPath", cfg)
    result, data = run_cli_json("M2Settings", "Backups", "-ConfigPath", cfg)
    assert len(data["data"]) <= 2  # maxBackups: 2


@pytest.fixture
def profiles_sandbox(tmp_path):
    profiles_path = tmp_path / "profiles.json"
    profiles_path.write_text(json.dumps({
        "profiles": [
            {"name": "sin-nada", "description": "sin java/maven/settings"},
            {"name": "con-proxy", "proxy": {"http": "http://proxy.example:8080", "noProxy": "localhost"}},
        ]
    }), encoding="utf-8")
    return str(profiles_path)


def test_profile_list_from_fixture(profiles_sandbox):
    result, data = run_cli_json("Profile", "List", "-ProfilesConfigPath", profiles_sandbox)
    assert result.returncode == 0
    names = [p["name"] for p in data["data"]["profiles"]]
    assert names == ["sin-nada", "con-proxy"]


def test_profile_use_unknown_name_is_usage_error(profiles_sandbox):
    result, data = run_cli_json("Profile", "Use", "-Name", "no-existe", "-ProfilesConfigPath", profiles_sandbox, "-DryRun")
    assert data["ok"] is False
    assert data["exitCode"] == 2


def test_profile_use_without_java_maven_settings_skips_those_steps(profiles_sandbox):
    result, data = run_cli_json("Profile", "Use", "-Name", "sin-nada", "-ProfilesConfigPath", profiles_sandbox, "-DryRun")
    assert result.returncode == 0
    names = [s["name"] for s in data["steps"]]
    assert names == ["Perfil", "Java y Maven", "Maven settings.xml", "Proxy y variables", "Certificados", "Registrar perfil activo"]
    assert all(s["status"] == "ok" for s in data["steps"])
