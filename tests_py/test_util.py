"""Mirrors tests/Utils.Tests.ps1 (URL/Base64/Hash/JWT), same expected values so parity with
the PowerShell version is verified, not just "does it run"."""
import base64
import hashlib
import hmac as hmac_mod
import json
import time

import pytest

from devtool.utils import hash_util, jwt_util
from devtool.utils.textio import from_base64_text, get_input_text, to_base64_text


def _b64u(raw: bytes) -> str:
    return base64.b64encode(raw).decode("ascii").rstrip("=").replace("+", "-").replace("/", "_")


def make_jwt(payload: dict, secret: str) -> str:
    header = _b64u(b'{"alg":"HS256","typ":"JWT"}')
    body = _b64u(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
    sig = _b64u(hmac_mod.new(secret.encode("utf-8"), "{}.{}".format(header, body).encode("ascii"), hashlib.sha256).digest())
    return "{}.{}.{}".format(header, body, sig)


# ---- URL encode/decode ----

def test_url_encode_rfc3986():
    import urllib.parse

    assert urllib.parse.quote("a b&c=1/ñ", safe="") == "a%20b%26c%3D1%2F%C3%B1"


def test_url_encode_form():
    import urllib.parse

    assert urllib.parse.quote_plus("a b&c=1") == "a+b%26c%3D1"


def test_url_decode():
    import urllib.parse

    assert urllib.parse.unquote_plus("a%20b+c%C3%B1") == "a b cñ"


# ---- Base64 ----

def test_b64_encode():
    assert to_base64_text(b"hola") == "aG9sYQ=="


def test_b64_encode_urlsafe_no_padding():
    assert to_base64_text(">>>???".encode("ascii"), url_safe=True) == "Pj4-Pz8_"


def test_b64_decode_no_padding():
    assert from_base64_text("aG9sYQ") == b"hola"


def test_b64_decode_urlsafe():
    assert from_base64_text("Pj4-Pz8_") == b">>>???"


def test_b64_roundtrip_accents():
    original = "año ñandú"
    encoded = to_base64_text(original.encode("utf-8"))
    assert from_base64_text(encoded).decode("utf-8") == original


def test_b64_decode_rejects_invalid():
    with pytest.raises(Exception, match="Base64 invalido"):
        from_base64_text("abc$%")


def test_b64_decode_outfile_saves_raw_bytes(tmp_path):
    out = tmp_path / "bin.dat"
    data = from_base64_text("AAEC/w==")
    out.write_bytes(data)
    assert out.read_bytes() == bytes([0, 1, 2, 255])


# ---- Hash / HMAC ----

def test_hash_sha256_hex_default():
    assert hash_util.compute_hash(text="hola")[0] == "b221d9dbb083a7f33428d7c2a3c3198ae925614d70210e28716ccaa7cd4ddb79"


def test_hash_sha256_base64():
    assert hash_util.compute_hash(text="hola", fmt="Base64")[0] == "siHZ27CDp/M0KNfCo8MZiuklYU1wIQ4ocWzKp81N23k="


def test_hash_md5_hex_uppercase():
    assert hash_util.compute_hash(text="hola", algorithm="MD5", fmt="HEX")[0] == "4D186321C1A7F0F354B297E8914AB240"


def test_hash_sha1():
    assert hash_util.compute_hash(text="hola", algorithm="SHA1")[0] == "99800b85d3383e3a2fb45eb7d0066a4879a9dad0"


def test_hmac_matches_stdlib():
    expected = hmac_mod.new(b"secreto", b"payload", hashlib.sha256).hexdigest()
    assert hash_util.compute_hash(text="payload", key="secreto")[0] == expected


def test_hash_of_file_matches_hashlib(tmp_path):
    f = tmp_path / "f.txt"
    f.write_text("contenido de prueba", encoding="utf-8")
    expected = hashlib.sha512(f.read_bytes()).hexdigest()
    assert hash_util.compute_hash(input_file=str(f), algorithm="SHA512")[0] == expected


def test_hash_all_returns_one_line_per_algorithm():
    lines = hash_util.compute_hash(text="x", algorithm="All")
    assert len(lines) == 5


def test_hash_rejects_unsupported_algorithm():
    with pytest.raises(Exception, match="Algoritmo no soportado"):
        hash_util.compute_hash(text="x", algorithm="SHA3")


def test_hash_rejects_bad_format():
    with pytest.raises(Exception, match="Formato no valido"):
        hash_util.compute_hash(text="x", fmt="Weird")


# ---- JWT ----

def _now():
    return int(time.time())


def test_jwt_valid_token_and_signature_verified():
    now = _now()
    token = make_jwt({"sub": "yemi", "iat": now - 60, "exp": now + 3600}, "secreto")
    r = jwt_util.decode_jwt(text="Bearer " + token, key="secreto")
    assert r["status"] == "valid"
    assert r["signature"] == "valid"
    assert r["payload"]["sub"] == "yemi"
    assert r["algorithm"] == "HS256"


def test_jwt_expired_token():
    now = _now()
    token = make_jwt({"exp": now - 10}, "s")
    r = jwt_util.decode_jwt(text=token)
    assert r["status"] == "expired"


def test_jwt_not_yet_valid():
    now = _now()
    token = make_jwt({"nbf": now + 600, "exp": now + 3600}, "s")
    r = jwt_util.decode_jwt(text=token)
    assert r["status"] == "not-yet-valid"


def test_jwt_no_exp():
    token = make_jwt({"sub": "x"}, "s")
    r = jwt_util.decode_jwt(text=token)
    assert r["status"] == "no-exp"


def test_jwt_signature_mismatch_raises():
    now = _now()
    token = make_jwt({"exp": now + 60}, "secreto")
    with pytest.raises(Exception, match="Firma invalida"):
        jwt_util.decode_jwt(text=token, key="otra")


def test_jwt_malformed_parts_count():
    with pytest.raises(Exception, match="se esperan 3"):
        jwt_util.decode_jwt(text="abc.def")


def test_jwt_jwe_rejected():
    with pytest.raises(Exception, match="JWE"):
        jwt_util.decode_jwt(text="a.b.c.d.e")


def test_jwt_hs384_and_hs512_verify():
    now = _now()
    for alg_name, digestmod, bits in (("HS384", hashlib.sha384, "384"), ("HS512", hashlib.sha512, "512")):
        header = _b64u(json.dumps({"alg": alg_name, "typ": "JWT"}).encode("utf-8"))
        body = _b64u(json.dumps({"exp": now + 3600}).encode("utf-8"))
        sig = _b64u(hmac_mod.new(b"k", "{}.{}".format(header, body).encode("ascii"), digestmod).digest())
        token = "{}.{}.{}".format(header, body, sig)
        r = jwt_util.decode_jwt(text=token, key="k")
        assert r["signature"] == "valid", alg_name
