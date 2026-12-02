"""Comando Confluence. Equivalente a lib/atlassian/ConfluenceCommands.ps1."""

from devtool.commands.atlassian_common import new_cookie_actions
from devtool.atlassian.confluence_client import (
    add_confluence_comment,
    get_confluence_config,
    get_confluence_page,
    new_confluence_page,
    publish_confluence_document,
    publish_confluence_documents,
    read_confluence_page,
    search_confluence,
    show_confluence_children,
    show_confluence_myself,
    show_confluence_pages,
    show_confluence_spaces,
    update_confluence_page,
)
from devtool.atlassian.confluence_markdown import get_confluence_body_from_input
from devtool.core.registry import Action, Command, Param, register_command


def _page_params():
    return [
        Param("PageId", help="Id o URL de la pagina"),
        Param("Title", help="Titulo de la pagina (alternativa a -PageId)"),
        Param("Space", help="Clave del espacio (default: defaultSpace)"),
    ]


def _body_params():
    return [
        Param("InputFile", help="Archivo .md (mismo Markdown que Jira: :::info, {status:X|color}, tablas, codigo) o .html/.xml (tal cual)"),
        Param("Content", help="Contenido en Markdown"),
    ]


def _run_me(p, ctx):
    return show_confluence_myself(get_confluence_config(ctx["confluenceConfigPath"]))


def _run_spaces(p, ctx):
    return show_confluence_spaces(get_confluence_config(ctx["confluenceConfigPath"]))


def _run_pages(p, ctx):
    return show_confluence_pages(get_confluence_config(ctx["confluenceConfigPath"]), p.get("Space"))


def _run_children(p, ctx):
    return show_confluence_children(get_confluence_config(ctx["confluenceConfigPath"]), p.get("PageId"))


def _run_search(p, ctx):
    return search_confluence(get_confluence_config(ctx["confluenceConfigPath"]), p.get("Search"), p.get("Space"))


def _run_read(p, ctx):
    return read_confluence_page(get_confluence_config(ctx["confluenceConfigPath"]), p.get("PageId"), p.get("Title"), p.get("Space"), p.get("OutFile"), raw=bool(p.get("Raw")))


def _run_create(p, ctx):
    cfg = get_confluence_config(ctx["confluenceConfigPath"])
    return new_confluence_page(cfg, p.get("Title"), p.get("Space"), p.get("ParentId"), get_confluence_body_from_input(p.get("InputFile"), p.get("Content")))


def _run_update(p, ctx):
    cfg = get_confluence_config(ctx["confluenceConfigPath"])
    page = get_confluence_page(cfg, p.get("PageId"), p.get("Title"), p.get("Space"))
    return update_confluence_page(cfg, page, get_confluence_body_from_input(p.get("InputFile"), p.get("Content")), append=bool(p.get("Append")))


def _run_publish(p, ctx):
    cfg = get_confluence_config(ctx["confluenceConfigPath"])
    if p.get("InputFile") or p.get("Content"):
        return publish_confluence_document(cfg, p.get("InputFile"), p.get("Content"), p.get("Title"), p.get("Space"), p.get("ParentId"), append=bool(p.get("Append")))
    return publish_confluence_documents(cfg)


def _run_comment(p, ctx):
    return add_confluence_comment(get_confluence_config(ctx["confluenceConfigPath"]), p.get("PageId"), p.get("Title"), p.get("Space"), p.get("Content"))


register_command(
    Command(
        name="Confluence", help="Confluence Cloud: leer, buscar y publicar documentacion", group="Atlassian",
        actions=[
            Action(name="Me", help="Verifica la sesion (cookie)", run=_run_me),
            *new_cookie_actions("Confluence"),
            Action(name="Spaces", help="Lista los espacios", run=_run_spaces),
            Action(name="Pages", help="Paginas de un espacio", params=[Param("Space", help="Clave del espacio (default: defaultSpace)")], run=_run_pages),
            Action(name="Children", help="Paginas hijas", params=[Param("PageId", required=True, help="Id o URL de la pagina")], run=_run_children),
            Action(
                name="Search", help="Busca paginas (texto libre o CQL si contiene = o ~)",
                params=[Param("Search", required=True, help="Texto o CQL"), Param("Space", help="Limitar a un espacio")],
                run=_run_search,
            ),
            Action(
                name="Read", help="Lee una pagina como Markdown (data.content)",
                params=_page_params() + [
                    Param("OutFile", help='Guardar en archivo (o "auto" = outputDir)'),
                    Param("Raw", type="switch", help="Formato Confluence (storage) en vez de Markdown"),
                ],
                run=_run_read,
            ),
            Action(
                name="Create", help="Crea una pagina", effect="write",
                params=[
                    Param("Title", required=True, help="Titulo"),
                    Param("Space", help="Clave del espacio (default: defaultSpace)"),
                    Param("ParentId", help="Id o URL de la pagina padre (default: defaultParentId); sin -Space usa el espacio del padre"),
                    *_body_params(),
                ],
                run=_run_create,
            ),
            Action(
                name="Update", help="Reemplaza el contenido de una pagina (o agrega al final con -Append)", effect="write",
                params=_page_params() + _body_params() + [Param("Append", type="switch", help="Agregar al final en vez de reemplazar")],
                run=_run_update,
            ),
            Action(
                name="Publish", help='Crea o reemplaza una pagina por titulo; sin -InputFile/-Content publica los "documents" de confluence.json',
                effect="write",
                params=_body_params() + [
                    Param("Title", help="Titulo (default: nombre del archivo)"),
                    Param("Space", help="Clave del espacio (default: defaultSpace)"),
                    Param("ParentId", help="Id o URL de la pagina padre"),
                    Param("Append", type="switch", help="Si existe, agregar al final"),
                ],
                run=_run_publish,
            ),
            Action(
                name="Comment", help="Agrega un comentario a una pagina", effect="write",
                params=_page_params() + [Param("Content", required=True, help="Comentario en Markdown")],
                run=_run_comment,
            ),
        ],
    )
)
