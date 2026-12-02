"""Comando Jira. Equivalente a lib/atlassian/JiraCommands.ps1."""

from devtool.atlassian.http import get_jira_config
from devtool.commands.atlassian_common import new_cookie_actions
from devtool.core.errors import UsageError
from devtool.atlassian.jira_client import (
    add_jira_comment,
    new_jira_subtask,
    set_jira_field,
    show_jira_fields,
    show_jira_myself,
    show_jira_search,
    show_jira_subtasks,
)
from devtool.core.registry import Action, Command, Param, register_command


def _text_input(text, file, what):
    if not file:
        return text
    import os

    if not os.path.isfile(file):
        raise UsageError("No existe el archivo de {} : {}".format(what, file))
    with open(file, "r", encoding="utf-8") as fh:
        return fh.read()


def _target_param():
    return Param("Target", values=["Issue", "Subtasks", "All"], default="Issue", help="Issue = los tickets indicados, Subtasks = sus subtareas, All = ambos")


def _run_me(p, ctx):
    return show_jira_myself(get_jira_config(ctx["jiraConfigPath"]))


def _run_subtasks(p, ctx):
    return show_jira_subtasks(get_jira_config(ctx["jiraConfigPath"]), p.get("Issue"))


def _run_search(p, ctx):
    return show_jira_search(get_jira_config(ctx["jiraConfigPath"]), p.get("Jql"), p.get("Type"), p.get("Project"), p.get("Status"), p.get("Max") or 50)


def _run_fields(p, ctx):
    return show_jira_fields(get_jira_config(ctx["jiraConfigPath"]), p.get("Filter"))


def _run_create_subtask(p, ctx):
    description = _text_input(p.get("Description"), p.get("DescriptionFile"), "descripcion")
    return new_jira_subtask(
        get_jira_config(ctx["jiraConfigPath"]), p.get("Issue"), p.get("Summary") or [], description, p.get("Assignee"),
        summary_file=p.get("SummaryFile"),
    )


def _run_update_field(p, ctx):
    value = _text_input(p.get("Value"), p.get("ValueFile"), "valor")
    return set_jira_field(get_jira_config(ctx["jiraConfigPath"]), p.get("Issue"), p.get("Field"), value, p.get("ValueJson"), p.get("Target") or "Issue")


def _run_comment(p, ctx):
    comment = _text_input(p.get("Comment"), p.get("CommentFile"), "comentario")
    return add_jira_comment(get_jira_config(ctx["jiraConfigPath"]), p.get("Issue"), comment, p.get("Target") or "Issue")


register_command(
    Command(
        name="Jira", help="Jira Cloud: subtareas, campos y comentarios (cookie de sesion)", group="Atlassian",
        actions=[
            Action(name="Me", help="Verifica la sesion (cookie) y muestra cuando vence", run=_run_me),
            *new_cookie_actions("Jira"),
            Action(
                name="Subtasks", help="Ticket y sus subtareas",
                params=[Param("Issue", type="string[]", required=True, help="Clave(s): PROJ-1,PROJ-2")],
                run=_run_subtasks,
            ),
            Action(
                name="Search", help="Busca tickets por JQL o por tipo, proyecto y estado",
                params=[
                    Param("Jql", help='Consulta JQL completa (ej. "project = KAN AND issuetype = Task")'),
                    Param("Type", help="Tipo de ticket: Task, Bug, Story, Subtask..."),
                    Param("Project", help="Clave del proyecto (KAN)"),
                    Param("Status", help="Estado (nombre exacto)"),
                    Param("Max", type="int", default=50, help="Maximo de tickets"),
                ],
                examples=[
                    "dev-tool Jira Search -Type Task", 'dev-tool Jira Search -Project KAN -Status "En curso"',
                    'dev-tool Jira Search -Jql "assignee = currentUser() ORDER BY updated DESC"',
                ],
                run=_run_search,
            ),
            Action(
                name="Fields", help="Busca campos por id o nombre (para UpdateField)",
                params=[Param("Filter", help="Texto a buscar en id o nombre")],
                run=_run_fields,
            ),
            Action(
                name="CreateSubtask", help="Crea una o varias subtareas", effect="write",
                params=[
                    Param("Issue", required=True, help="Ticket padre"),
                    Param("Summary", type="string[]", no_split=True, help="Resumen (desde PowerShell admite varios)"),
                    Param("SummaryFile", help="Archivo con un resumen por linea"),
                    Param("Description", help="Descripcion en Markdown (\\n = salto de linea)"),
                    Param("DescriptionFile", help="Archivo Markdown con la descripcion (titulos, tablas, codigo, :::info, {status:X})"),
                    Param("Assignee", help="me, email o accountId"),
                ],
                run=_run_create_subtask,
            ),
            Action(
                name="UpdateField", help="Actualiza un campo", effect="write",
                params=[
                    Param("Issue", type="string[]", required=True, help="Clave(s)"),
                    Param("Field", required=True, help="Id o nombre del campo"),
                    Param("Value", help="Valor (listas separadas por coma; description admite Markdown)"),
                    Param("ValueFile", help="Archivo con el valor (Markdown para description)"),
                    Param("ValueJson", help='Valor JSON exacto ("null" vacia el campo)'),
                    _target_param(),
                ],
                run=_run_update_field,
            ),
            Action(
                name="Comment", help="Agrega un comentario", effect="write",
                params=[
                    Param("Issue", type="string[]", required=True, help="Clave(s)"),
                    Param("Comment", help="Texto en Markdown (\\n = salto de linea)"),
                    Param("CommentFile", help="Archivo Markdown con el comentario"),
                    _target_param(),
                ],
                run=_run_comment,
            ),
        ],
    )
)
