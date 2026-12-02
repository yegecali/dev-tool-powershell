"""Tests del area Atlassian (Jira/Confluence): cookie, conversores Markdown, SetCookie y JSON del CLI.

No hay sitio Atlassian real disponible para pruebas de integracion: config/jira.json y
config/confluence.json en este repo apuntan a dominios de ejemplo ("fakesitechanges.atlassian.net",
"miempresa.atlassian.net"), no a un Jira/Confluence real de una empresa. Por eso estos tests cubren
los conversores y la logica de cookie con datos fabricados, y usan un servidor HTTP local para
probar la capa HTTP real (urllib.request, manejo de 401, etc.) sin tocar ningun sitio real.
"""

import base64
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timedelta, timezone

import pytest

PYTHON_EXE = sys.executable
REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

sys.path.insert(0, REPO_ROOT)

from devtool.atlassian.cookie import extract_atlassian_token, get_atlassian_cookie_info  # noqa: E402
from devtool.atlassian.confluence_markdown import (  # noqa: E402
    from_confluence_storage,
    to_confluence_storage,
    to_storage_inline,
)
from devtool.atlassian.jira_markdown import to_adf_inline, to_jira_adf  # noqa: E402


def _fake_jwt(exp_delta_seconds=3600, alg="HS256"):
    def b64url(data: bytes) -> str:
        return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")

    header = b64url(json.dumps({"alg": alg, "typ": "JWT"}).encode())
    now = datetime.now(timezone.utc)
    payload = b64url(json.dumps({"exp": int((now + timedelta(seconds=exp_delta_seconds)).timestamp())}).encode())
    return "{}.{}.fakesig".format(header, payload)


# ---------------------------------------------------------------------------
# extract_atlassian_token: los 4 formatos que SetCookie debe aceptar
# ---------------------------------------------------------------------------

@pytest.mark.parametrize("raw, expected", [
    ("abc123", "abc123"),
    ("tenant.session.token=abc123", "abc123"),
    ("Cookie: tenant.session.token=abc123; other=x", "abc123"),
    ("cookie: tenant.session.token=abc123; foo=bar", "abc123"),
    ('curl \'https://x.atlassian.net\' -H \'cookie: tenant.session.token=abc123; foo=bar\'', "abc123"),
    ('  "abc123"  ', "abc123"),
    ("", None),
    ("name=value; other=x", None),  # header completo sin la cookie buscada -> no se puede extraer
])
def test_extract_atlassian_token(raw, expected):
    assert extract_atlassian_token(raw, "tenant.session.token") == expected


# ---------------------------------------------------------------------------
# get_atlassian_cookie_info: vigente / vencida / sin exp / no-JWT
# ---------------------------------------------------------------------------

def test_cookie_info_valid():
    info = get_atlassian_cookie_info(_fake_jwt(3600))
    assert info.is_jwt is True
    assert info.expired is False
    assert info.expires_at is not None


def test_cookie_info_expired():
    info = get_atlassian_cookie_info(_fake_jwt(-3600))
    assert info.is_jwt is True
    assert info.expired is True


def test_cookie_info_not_a_jwt():
    info = get_atlassian_cookie_info("not-a-jwt-token")
    assert info.is_jwt is False
    assert info.expires_at is None
    assert info.expired is False


def test_cookie_info_no_exp_claim():
    def b64url(data: bytes) -> str:
        return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")

    token = "{}.{}.sig".format(b64url(b'{"alg":"HS256"}'), b64url(b'{"sub":"me"}'))
    info = get_atlassian_cookie_info(token)
    assert info.is_jwt is True
    assert info.expires_at is None
    assert info.expired is False


# ---------------------------------------------------------------------------
# Jira Markdown -> ADF
# ---------------------------------------------------------------------------

def test_adf_inline_bold_italic_code_link_status():
    nodes = to_adf_inline("**b** *i* `c` [t](http://x) {status:OK|green}")
    assert nodes[0] == {"type": "text", "text": "b", "marks": [{"type": "strong"}]}
    assert {"type": "text", "text": "i", "marks": [{"type": "em"}]} in nodes
    assert {"type": "text", "text": "c", "marks": [{"type": "code"}]} in nodes
    link = next(n for n in nodes if n.get("marks") and n["marks"][0]["type"] == "link")
    assert link["marks"][0]["attrs"]["href"] == "http://x"
    status = next(n for n in nodes if n["type"] == "status")
    assert status["attrs"] == {"text": "OK", "color": "green"}


def test_adf_status_invalid_color_defaults_neutral():
    nodes = to_adf_inline("{status:X|notacolor}")
    assert nodes[0]["attrs"]["color"] == "neutral"


def test_adf_heading_levels():
    doc = to_jira_adf("# H1\n## H2\n### H3")
    levels = [b["attrs"]["level"] for b in doc["content"] if b["type"] == "heading"]
    assert levels == [1, 2, 3]


def test_adf_code_block_with_language():
    doc = to_jira_adf("```python\nprint(1)\n```")
    block = doc["content"][0]
    assert block["type"] == "codeBlock"
    assert block["attrs"]["language"] == "python"
    assert block["content"][0]["text"] == "print(1)"


def test_adf_panel():
    doc = to_jira_adf(":::warning\nOjo con esto\n:::")
    panel = doc["content"][0]
    assert panel["type"] == "panel"
    assert panel["attrs"]["panelType"] == "warning"
    assert panel["content"][0]["type"] == "paragraph"


def test_adf_table_with_header():
    doc = to_jira_adf("| a | b |\n|---|---|\n| 1 | 2 |")
    table = doc["content"][0]
    assert table["type"] == "table"
    assert len(table["content"]) == 2  # header row + 1 data row
    assert table["content"][0]["content"][0]["type"] == "tableHeader"
    assert table["content"][1]["content"][0]["type"] == "tableCell"


def test_adf_table_without_header():
    doc = to_jira_adf("| a | b |\n| c | d |")
    table = doc["content"][0]
    assert len(table["content"]) == 2
    assert table["content"][0]["content"][0]["type"] == "tableCell"


def test_adf_bullet_and_ordered_list():
    doc = to_jira_adf("- uno\n- dos")
    assert doc["content"][0]["type"] == "bulletList"
    assert len(doc["content"][0]["content"]) == 2
    doc2 = to_jira_adf("1. uno\n2. dos")
    assert doc2["content"][0]["type"] == "orderedList"


def test_adf_rule():
    doc = to_jira_adf("texto\n\n---\n\nmas texto")
    assert any(b["type"] == "rule" for b in doc["content"])


def test_adf_multiline_paragraph_hard_break():
    doc = to_jira_adf("linea1\nlinea2")
    para = doc["content"][0]
    assert para["type"] == "paragraph"
    assert {"type": "hardBreak"} in para["content"]


def test_adf_backslash_n_normalized():
    doc = to_jira_adf("linea1\\nlinea2")
    para = doc["content"][0]
    assert {"type": "hardBreak"} in para["content"]


def test_adf_nested_panel_with_list():
    doc = to_jira_adf(":::info\n- a\n- b\n:::")
    panel = doc["content"][0]
    assert panel["content"][0]["type"] == "bulletList"


# ---------------------------------------------------------------------------
# Confluence Markdown <-> storage format
# ---------------------------------------------------------------------------

def test_storage_inline_escapes_html_and_applies_marks():
    out = to_storage_inline("**b** <tag> & *i*")
    assert "<strong>b</strong>" in out
    assert "&lt;tag&gt;" in out
    assert "<em>i</em>" in out


def test_storage_inline_status_and_code_protected_from_escaping():
    out = to_storage_inline("`<x>` {status:A|red}")
    assert "<code>&lt;x&gt;</code>" in out
    assert '<ac:structured-macro ac:name="status">' in out
    assert '<ac:parameter ac:name="colour">Red</ac:parameter>' in out


@pytest.mark.parametrize("md_type, macro", [
    ("info", "info"), ("success", "tip"), ("note", "note"), ("warning", "note"), ("error", "warning"),
])
def test_storage_panel_macro_mapping(md_type, macro):
    storage = to_confluence_storage(":::{}\ntexto\n:::".format(md_type))
    assert 'ac:name="{}"'.format(macro) in storage


def test_storage_code_block_language_mapped():
    storage = to_confluence_storage("```python\nprint(1)\n```")
    assert '<ac:parameter ac:name="language">py</ac:parameter>' in storage
    assert "<![CDATA[print(1)]]>" in storage


def test_storage_table_with_header():
    storage = to_confluence_storage("| a | b |\n|---|---|\n| 1 | 2 |")
    assert "<th>a</th>" in storage
    assert "<td>1</td>" in storage


def test_storage_list_and_heading():
    storage = to_confluence_storage("# T\n- uno\n- dos")
    assert "<h1>T</h1>" in storage
    assert storage.count("<li>") == 2
    assert "<ul>" in storage and "</ul>" in storage


def test_confluence_storage_roundtrip_preserves_structure():
    md = "# Titulo\n\nParrafo con **negrita** y `codigo` y {status:OK|green}.\n\n- uno\n- dos\n\n| a | b |\n|---|---|\n| 1 | 2 |"
    storage = to_confluence_storage(md)
    back = from_confluence_storage(storage)
    assert "# Titulo" in back
    assert "**negrita**" in back
    assert "`codigo`" in back
    assert "{status:OK|green}" in back
    assert "- uno" in back and "- dos" in back
    assert "| a | b |" in back
    assert "|---|---|" in back


def test_confluence_storage_roundtrip_code_block_preserves_exact_bytes():
    md = "```python\nprint('<>&')\n```"
    storage = to_confluence_storage(md)
    back = from_confluence_storage(storage)
    assert "print('<>&')" in back  # protegido con base64 durante el roundtrip, no debe escaparse


# ---------------------------------------------------------------------------
# get_confluence_body_from_input: .md vs .html/.xml, y el header de "Read -OutFile"
# ---------------------------------------------------------------------------

def test_confluence_body_from_html_file_passthrough(tmp_path):
    from devtool.atlassian.confluence_markdown import get_confluence_body_from_input

    f = tmp_path / "page.html"
    f.write_text("<p>raw</p>", encoding="utf-8")
    assert get_confluence_body_from_input(str(f), None) == "<p>raw</p>"


def test_confluence_body_from_md_file_strips_read_header(tmp_path):
    from devtool.atlassian.confluence_markdown import get_confluence_body_from_input

    f = tmp_path / "page.md"
    f.write_text("<!-- Fuente: http://x -->\n# Mi Titulo\n\nContenido real\n", encoding="utf-8")
    body = get_confluence_body_from_input(str(f), None)
    assert "Fuente" not in body
    assert "<p>Contenido real</p>" in body


def test_confluence_body_missing_input_raises():
    from devtool.atlassian.confluence_markdown import get_confluence_body_from_input

    with pytest.raises(Exception):
        get_confluence_body_from_input(None, None)


# ---------------------------------------------------------------------------
# SetCookie end-to-end (sin red real): -NoVerify contra un jira.json de prueba
# ---------------------------------------------------------------------------

def _run_cli(*args, cwd=None):
    result = subprocess.run(
        [PYTHON_EXE, "dev-tool.py", *args, "-Json"], cwd=cwd or REPO_ROOT, capture_output=True, text=True,
    )
    return json.loads(result.stdout.strip().splitlines()[-1]), result


def test_jira_setcookie_novorify_writes_to_config_file(tmp_path):
    jira_json = tmp_path / "jira.json"
    jira_json.write_text(json.dumps({
        "baseUrl": "https://example-test.atlassian.net", "email": "a@b.com", "cookieName": "tenant.session.token",
        "cookie": "oldvalue", "timeoutSeconds": 10,
    }), encoding="utf-8")
    confluence_json = tmp_path / "confluence.json"
    confluence_json.write_text(json.dumps({
        "baseUrl": "https://example-test.atlassian.net/wiki", "cookieName": "tenant.session.token",
        "cookie": "oldvalue", "timeoutSeconds": 10,
    }), encoding="utf-8")

    token = _fake_jwt(3600)
    data, result = _run_cli(
        "Jira", "SetCookie", "-Cookie", token, "-NoVerify",
        "-JiraConfigPath", str(jira_json), "-ConfluenceConfigPath", str(confluence_json),
    )
    assert data["ok"] is True, result.stdout + result.stderr
    assert data["data"]["verified"] is False
    assert "jira.json" in data["data"]["storedIn"]

    saved = json.loads(jira_json.read_text(encoding="utf-8"))
    assert saved["cookie"] == token
    # confluence.json tenia la misma cookie literal ("oldvalue"): tambien se actualiza
    saved_conf = json.loads(confluence_json.read_text(encoding="utf-8"))
    assert saved_conf["cookie"] == token


def test_jira_setcookie_expired_token_is_usage_error(tmp_path):
    jira_json = tmp_path / "jira.json"
    jira_json.write_text(json.dumps({
        "baseUrl": "https://example-test.atlassian.net", "cookieName": "tenant.session.token",
        "cookie": "oldvalue", "timeoutSeconds": 10,
    }), encoding="utf-8")
    token = _fake_jwt(-3600)
    data, result = _run_cli("Jira", "SetCookie", "-Cookie", token, "-NoVerify", "-JiraConfigPath", str(jira_json))
    assert data["ok"] is False
    assert data["exitCode"] == 2
    assert "vencida" in data["error"]["message"]


def test_jira_setcookie_without_cookie_or_clipboard_is_usage_error(tmp_path):
    jira_json = tmp_path / "jira.json"
    jira_json.write_text(json.dumps({
        "baseUrl": "https://example-test.atlassian.net", "cookieName": "tenant.session.token",
        "cookie": "oldvalue", "timeoutSeconds": 10,
    }), encoding="utf-8")
    data, result = _run_cli("Jira", "SetCookie", "-NonInteractive", "-JiraConfigPath", str(jira_json))
    assert data["ok"] is False
    assert data["exitCode"] == 2


# ---------------------------------------------------------------------------
# Jira Cookie / Confluence Cookie (status sin red) end-to-end con cookie fabricada
# ---------------------------------------------------------------------------

@pytest.mark.parametrize("delta, expected_status", [
    (48 * 3600, "ok"),
    (3600, "expiring"),
    (-3600, "expired"),
])
def test_jira_cookie_status_end_to_end(tmp_path, delta, expected_status):
    token = _fake_jwt(delta)
    jira_json = tmp_path / "jira.json"
    jira_json.write_text(json.dumps({
        "baseUrl": "https://example-test.atlassian.net", "cookieName": "tenant.session.token",
        "cookie": token, "timeoutSeconds": 10,
    }), encoding="utf-8")
    data, result = _run_cli("Jira", "Cookie", "-JiraConfigPath", str(jira_json))
    assert data["ok"] is True, result.stdout + result.stderr
    assert data["data"]["status"] == expected_status


def test_jira_cookie_status_missing(tmp_path):
    jira_json = tmp_path / "jira.json"
    jira_json.write_text(json.dumps({
        "baseUrl": "https://example-test.atlassian.net", "cookieName": "tenant.session.token",
        "cookie": "", "timeoutSeconds": 10,
    }), encoding="utf-8")
    data, result = _run_cli("Jira", "Cookie", "-JiraConfigPath", str(jira_json))
    assert data["ok"] is True
    assert data["data"]["status"] == "missing"


# ---------------------------------------------------------------------------
# Capa HTTP real (urllib.request) contra un servidor local que simula Jira:
# cubre el manejo de 401 -> COOKIE_EXPIRED y una respuesta JSON normal.
# ---------------------------------------------------------------------------

@pytest.fixture()
def fake_jira_server():
    import http.server
    import threading

    captured = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            captured["path"] = self.path
            captured["cookie"] = self.headers.get("Cookie")
            if self.path.startswith("/unauthorized"):
                self.send_response(401)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                self.wfile.write(b'{"errorMessages":["not logged in"]}')
                return
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"displayName": "Test User", "accountId": "123", "emailAddress": "t@example.com"}).encode())

        def log_message(self, *a):
            pass

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield server, captured
    finally:
        server.shutdown()
        thread.join(timeout=5)


def test_call_atlassian_api_success(fake_jira_server):
    from devtool.atlassian.http import call_atlassian_api

    server, captured = fake_jira_server
    cfg = {
        "product": "Jira", "baseUrl": "http://127.0.0.1:{}".format(server.server_port), "timeoutSec": 5,
        "headers": {"Accept": "application/json", "Cookie": "tenant.session.token=abc", "X-Atlassian-Token": "no-check"},
    }
    res = call_atlassian_api(cfg, "/rest/api/3/myself")
    assert res["displayName"] == "Test User"
    assert captured["cookie"] == "tenant.session.token=abc"


def test_call_atlassian_api_401_raises_cookie_expired(fake_jira_server):
    from devtool.atlassian.http import call_atlassian_api
    from devtool.core.errors import DevToolError

    server, _ = fake_jira_server
    cfg = {
        "product": "Jira", "baseUrl": "http://127.0.0.1:{}".format(server.server_port), "timeoutSec": 5,
        "headers": {"Accept": "application/json", "Cookie": "tenant.session.token=abc", "X-Atlassian-Token": "no-check"},
    }
    with pytest.raises(DevToolError) as exc_info:
        call_atlassian_api(cfg, "/unauthorized")
    assert exc_info.value.code == "COOKIE_EXPIRED"


def test_call_atlassian_api_missing_cookie_raises_cookie_missing():
    from devtool.atlassian.http import call_atlassian_api
    from devtool.core.errors import DevToolError

    cfg = {"product": "Jira", "baseUrl": "http://127.0.0.1:1", "timeoutSec": 5, "headers": {"Cookie": None}}
    with pytest.raises(DevToolError) as exc_info:
        call_atlassian_api(cfg, "/rest/api/3/myself")
    assert exc_info.value.code == "COOKIE_MISSING"


def test_jira_me_end_to_end_against_fake_server(tmp_path, fake_jira_server):
    server, _ = fake_jira_server
    jira_json = tmp_path / "jira.json"
    jira_json.write_text(json.dumps({
        "baseUrl": "http://127.0.0.1:{}".format(server.server_port), "email": "t@example.com",
        "cookieName": "tenant.session.token", "cookie": "faketoken", "timeoutSeconds": 10,
    }), encoding="utf-8")
    data, result = _run_cli("Jira", "Me", "-JiraConfigPath", str(jira_json))
    assert data["ok"] is True, result.stdout + result.stderr
    assert data["data"]["displayName"] == "Test User"
    assert data["data"]["email"] == "t@example.com"
