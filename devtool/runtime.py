"""Banderas globales de la invocacion actual (equivalente a $script:DryRun / $script:Quiet en
PowerShell). cli.py las fija una vez resuelta la invocacion; los modulos de comandos las leen."""

dry_run = False
quiet = False
non_interactive = False
