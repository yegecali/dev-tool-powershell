"""Mirrors tests/Git.Tests.ps1: Git File/Commit/ChangesSince against a throwaway local repo
(never touches this repo's own history). Relies on the session-scoped env cleanup in
conftest.py that strips broken leftover GIT_CONFIG_* vars from an unrelated tool."""
import subprocess

import pytest

from devtool.utils.git_repo import invoke_git_changes_since, invoke_git_get_file, invoke_git_show_commit


def _git(repo, *args):
    subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True)


def _git_out(repo, *args):
    r = subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True)
    return r.stdout.strip()


@pytest.fixture
def test_repo(tmp_path):
    repo = tmp_path / "repo"
    repo.mkdir()
    _git(repo, "init", "-q", "-b", "main", ".")
    _git(repo, "config", "user.email", "test@example.com")
    _git(repo, "config", "user.name", "Test")
    (repo / "a.txt").write_text("uno", encoding="utf-8")
    _git(repo, "add", "a.txt")
    _git(repo, "commit", "-q", "-m", "primero")
    (repo / "a.txt").write_text("dos", encoding="utf-8")
    (repo / "b.txt").write_text("tres", encoding="utf-8")
    _git(repo, "add", "a.txt", "b.txt")
    _git(repo, "commit", "-q", "-m", "segundo")
    return repo


def test_git_file_reads_head(test_repo, tmp_path):
    out = tmp_path / "a-out.txt"
    r = invoke_git_get_file("a.txt", str(out), str(test_repo), "HEAD")
    assert r["path"] == "a.txt"
    assert "dos" in out.read_text(encoding="utf-8")


def test_git_file_reads_older_commit(test_repo, tmp_path):
    first = _git_out(test_repo, "log", "--format=%H", "--reverse").splitlines()[0]
    out = tmp_path / "a-first.txt"
    invoke_git_get_file("a.txt", str(out), str(test_repo), first)
    assert "uno" in out.read_text(encoding="utf-8")


def test_git_file_missing_raises(test_repo, tmp_path):
    with pytest.raises(Exception):
        invoke_git_get_file("no-existe.txt", str(tmp_path / "x.txt"), str(test_repo), "HEAD")


def test_git_commit_metadata_and_files_changed(test_repo):
    sha = _git_out(test_repo, "log", "-1", "--format=%H")
    r = invoke_git_show_commit(sha, str(test_repo), stat=True)
    assert r["commit"] == sha
    assert r["subject"] == "segundo"
    joined = "\n".join(r["filesChanged"])
    assert "a.txt" in joined
    assert "b.txt" in joined


def test_git_changes_since_lists_commits(test_repo):
    first = _git_out(test_repo, "log", "--format=%H", "--reverse").splitlines()[0]
    r = invoke_git_changes_since(first, str(test_repo), None, stat=True)
    assert len(r["commits"]) == 1
    assert r["commits"][0]["subject"] == "segundo"


def test_git_changes_since_missing_ref_raises(test_repo):
    with pytest.raises(Exception):
        invoke_git_changes_since("no-existe", str(test_repo), None, stat=True)
