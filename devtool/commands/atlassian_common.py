"""Acciones de cookie compartidas por Jira y Confluence (SetCookie/Cookie). Equivalente a la
funcion New-CookieActions de lib/atlassian/CookieUpdate.ps1."""

from typing import List

from devtool.core import ui
from devtool.core.registry import Action, Param


def _config_path_key(product: str) -> str:
    return "confluenceConfigPath" if product == "Confluence" else "jiraConfigPath"


def _other_config_path_key(product: str) -> str:
    return "jiraConfigPath" if product == "Confluence" else "confluenceConfigPath"


def _run_set_cookie(product: str):
    def run(p, ctx):
        from devtool.atlassian.cookie_update import update_atlassian_cookie

        main = ctx[_config_path_key(product)]
        other = ctx[_other_config_path_key(product)]
        return update_atlassian_cookie(
            main, product=product, cookie=p.get("Cookie"), from_clipboard=bool(p.get("FromClipboard")),
            no_verify=bool(p.get("NoVerify")), related_config_paths=[other],
        )

    return run


def _run_cookie_status(product: str):
    def run(p, ctx):
        from devtool.atlassian.cookie import get_atlassian_cookie_status

        path = ctx[_config_path_key(product)]
        s = get_atlassian_cookie_status(path, product)
        level = {"ok": "Ok", "unknown": "Info"}.get(s["status"], "Warn")
        ui.write_log("Cookie de {}: {}".format(product, s["detail"]), level)
        if s["status"] in ("expired", "missing", "expiring"):
            ui.write_log("Actualizala con: dev-tool {} SetCookie -FromClipboard".format(product))
        return s

    return run


def new_cookie_actions(product: str) -> List[Action]:
    return [
        Action(
            name="SetCookie", help="Actualiza la cookie de sesion: la valida contra Atlassian y la guarda (variable de usuario o config)",
            effect="write",
            params=[
                Param("Cookie", secret=True, help="Valor de tenant.session.token (o el header Cookie / linea de curl completos)"),
                Param("FromClipboard", type="switch", help="Tomar la cookie del portapapeles"),
                Param("NoVerify", type="switch", help="Guardar sin validar contra Atlassian"),
            ],
            examples=["dev-tool {} SetCookie -FromClipboard".format(product), 'dev-tool {} SetCookie -Cookie "eyJ..."'.format(product)],
            run=_run_set_cookie(product),
        ),
        Action(
            name="Cookie", help="Estado de la cookie sin usar la red: definida, vigente o vencida y cuando vence",
            run=_run_cookie_status(product),
        ),
    ]
