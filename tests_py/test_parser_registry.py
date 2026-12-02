"""Mirrors tests/Registry.Tests.ps1: parser/registry contract parity with the PowerShell version."""
import pytest

from devtool.core import registry
from devtool.commands import git_commands, port_commands, util_commands  # noqa: F401  (register on import)
from devtool.core.errors import UsageError
from devtool.core.help import get_catalog
from devtool.core.parser import resolve_invocation


def test_core_commands_registered():
    # Only commands actually ported to Python so far (see MIGRATION_PYTHON.md).
    for name in ("Help", "Util", "Git", "Port"):
        assert registry.get_command(name) is not None, "falta el comando {}".format(name)


def test_each_action_has_help_and_no_duplicate_param_names():
    for cmd in registry.COMMANDS.values():
        for action in cmd.actions:
            assert action.help, "{} {} sin descripcion".format(cmd.name, action.name)
            names = [p.name for p in action.params]
            assert len(set(names)) == len(names), "{} {} repite parametros".format(cmd.name, action.name)


def test_no_action_param_collides_with_global():
    global_names = {g.name for g in registry.GLOBAL_PARAMS}
    for cmd in registry.COMMANDS.values():
        for action in cmd.actions:
            for p in action.params:
                assert p.name not in global_names


def test_catalog_is_json_serializable():
    import json

    json.dumps(get_catalog(), ensure_ascii=False)


def test_parses_command_action_and_typed_params():
    inv = resolve_invocation(["Util", "Hash", "-Text", "hola", "-Algorithm", "SHA1", "-Json"])
    assert inv.command_name == "Util"
    assert inv.action_name == "Hash"
    assert inv.params["Text"] == "hola"
    assert inv.params["Algorithm"] == "SHA1"
    assert inv.globals["Json"] is True


def test_global_options_before_command():
    inv = resolve_invocation(["-Json", "Util", "Hash", "-Text", "x"])
    assert inv.globals["Json"] is True


def test_colon_syntax_and_switch_with_value():
    inv = resolve_invocation(["Util", "B64Encode", "-Text:x", "-UrlSafe:false"])
    assert inv.params["Text"] == "x"
    assert inv.params["UrlSafe"] is False


def test_comma_separated_list_param():
    inv = resolve_invocation(["Port", "Who", "-Port", "8080,9092"])
    assert inv.params["Port"] == ["8080", "9092"]


def test_free_text_param_not_split_on_commas():
    # Util has no free-text no_split param in the registry today, but the parser-level
    # contract (only string[] splits on comma) is what we assert directly.
    from devtool.core.registry import Param
    from devtool.core.parser import to_param_value

    spec = Param("Message", no_split=True)
    assert to_param_value(spec, "a, b") == "a, b"


def test_pipeline_input_fills_param():
    inv = resolve_invocation(["Util", "Hash"], pipeline_input=["hola"])
    assert inv.params["Text"] == "hola"


def test_value_starting_with_dash_is_taken_as_value():
    inv = resolve_invocation(["Util", "Hash", "-Text", "-abc"])
    assert inv.params["Text"] == "-abc"


def test_case_sensitive_values_preserved():
    inv_upper = resolve_invocation(["Util", "Hash", "-Text", "x", "-Format", "HEX"])
    assert inv_upper.params["Format"] == "HEX"
    inv_lower = resolve_invocation(["Util", "Hash", "-Text", "x", "-Format", "hex"])
    assert inv_lower.params["Format"] == "Hex"


def test_allowed_values_normalized_case_insensitively():
    inv = resolve_invocation(["Util", "Hash", "-Text", "x", "-Algorithm", "sha512"])
    assert inv.params["Algorithm"] == "SHA512"


def test_defaults_applied():
    inv = resolve_invocation(["Util", "Hash", "-Text", "x"])
    assert inv.params["Algorithm"] == "SHA256"
    assert inv.params["UrlSafe"] is False


@pytest.mark.parametrize(
    "tokens,message_substr",
    [
        (["Utilidad-inexistente"], "Comando desconocido"),
        (["Util", "Foo"], "Accion de Util no valida"),
        (["Util", "Hash", "-Texto", "t"], "Parametro desconocido"),
        (["Git", "File"], "Falta -FilePath"),
        (["Util", "Hash", "-Algorithm", "Foo"], "Permitidos"),
        (["Util", "Hash", "-Text"], "Falta el valor de -Text"),
        (["Util", "Hash", "-Text", "x", "y"], "Argumento inesperado"),
    ],
)
def test_usage_errors(tokens, message_substr):
    with pytest.raises(UsageError) as exc:
        resolve_invocation(tokens)
    assert message_substr in str(exc.value)
