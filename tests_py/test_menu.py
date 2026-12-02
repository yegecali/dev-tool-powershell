"""Menu interactivo (devtool/menu.py): no se puede probar via subprocess porque AGENTS.md hace que
el CLI entre en modo no interactivo automaticamente en cuanto stdin esta redirigido (lo que hace
cualquier subprocess de pytest) - justamente el comportamiento que test_cli_e2e.py ya verifica
(test_no_command_or_action_exit2_no_menu). Aqui se prueba devtool.menu directamente, simulando al
usuario con un builtins.input con guion, igual que MenuCore.ps1/MainMenu.ps1 original."""
from unittest.mock import patch

from devtool.core.registry import COMMANDS


def _sorted_commands():
    return sorted(COMMANDS.values(), key=lambda c: (c.group, c.name))


def _menu_indices(command_name, action_name):
    commands = _sorted_commands()
    cmd_idx = next(i for i, c in enumerate(commands) if c.name == command_name) + 1
    command = commands[cmd_idx - 1]
    act_idx = next(i for i, a in enumerate(command.actions) if a.name == action_name) + 1
    return command, command.actions[act_idx - 1], cmd_idx, act_idx


def _script_for(command, action, overrides=None):
    overrides = overrides or {}
    script = []
    for param in action.params:
        if param.name in overrides:
            script.append(overrides[param.name])
        elif param.type == "switch":
            script.append("")
        else:
            script.append("")
    return script


def test_menu_lists_all_registered_commands_and_groups():
    from devtool import menu

    with patch("builtins.input", side_effect=["0"]):
        with patch("builtins.print") as mock_print:
            menu.show_main_menu({})
    printed = "\n".join(str(c.args[0]) for c in mock_print.call_args_list if c.args)
    for command in COMMANDS.values():
        assert command.name in printed


def test_menu_runs_util_hash_action_with_prompted_params(capsys):
    from devtool import menu

    command, action, cmd_idx, act_idx = _menu_indices("Util", "Hash")
    script = [str(cmd_idx), str(act_idx)] + _script_for(command, action, overrides={"Text": "hola"}) + ["", "0", "0"]
    with patch("builtins.input", side_effect=script):
        menu.show_main_menu({})
    out = capsys.readouterr().out
    assert "b221d9dbb083a7f33428d7c2a3c3198ae925614d70210e28716ccaa7cd4ddb79" in out


def test_menu_shows_validation_error_without_crashing_the_loop(capsys):
    from devtool import menu

    command, action, cmd_idx, act_idx = _menu_indices("Util", "Hash")
    # Algorithm invalido -> ValueError/Exception dentro de la accion: el menu debe reportarlo y
    # seguir (no relanzar), igual que Invoke-MenuAction en PS1.
    script = [str(cmd_idx), str(act_idx)] + _script_for(command, action, overrides={"Text": "hola", "Algorithm": "NoExiste"}) + ["", "0", "0"]
    with patch("builtins.input", side_effect=script):
        menu.show_main_menu({})
    out = capsys.readouterr().out
    assert "Error en 'Util Hash'" in out


def test_menu_interactive_action_refuses_with_hint(capsys):
    from devtool import menu
    from devtool.core.registry import Action, Command

    fake_command = Command(name="FakeInteractive", help="x", group="Test", actions=[
        Action(name="Shell", help="x", effect="interactive", run=lambda p, ctx: None),
    ])
    with patch.dict(COMMANDS, {"FakeInteractive": fake_command}):
        commands = _sorted_commands()
        idx = next(i for i, c in enumerate(commands) if c.name == "FakeInteractive") + 1
        with patch("builtins.input", side_effect=[str(idx), "1", "0", "0"]):
            menu.show_main_menu({})
    out = capsys.readouterr().out
    assert "necesita hacerse fuera del menu" in out
