"""Comando Doctor. Equivalente a lib/diagnostics/Doctor.ps1 (registro) -> devtool/doctor.py (logica)."""

from devtool.diagnostics.doctor import invoke_doctor
from devtool.core.registry import Action, Command, Param, register_command


def _run_doctor(p, ctx):
    return invoke_doctor(ctx, online=bool(p.get("Online")))


register_command(
    Command(
        name="Doctor",
        help="Chequeo general del entorno (Java, Maven, config, servicios, Atlassian)",
        group="Diagnostico",
        actions=[
            Action(
                name="", help="Revisa el entorno y sugiere como corregir cada problema",
                params=[Param("Online", type="switch", help="Incluir chequeos con red: certificados y sesion de Jira/Confluence")],
                run=_run_doctor,
            ),
        ],
    )
)
