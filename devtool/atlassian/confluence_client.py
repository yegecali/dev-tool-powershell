"""Confluence: espacios, paginas, lectura, escritura y comentarios. Equivalente a
lib/atlassian/ConfluenceRead.ps1 y ConfluenceWrite.ps1."""

import os
import re
from typing import Any, Dict, List, Optional

from devtool.core import ui
from devtool.atlassian.http import call_atlassian_api, get_jira_config
from devtool.core.config import get_config_value, read_json_file, resolve_config_path
from devtool.atlassian.confluence_markdown import from_confluence_storage, get_confluence_body_from_input, to_confluence_storage
from devtool.core.errors import UsageError

_SPACE_ID_CACHE: Dict[str, str] = {}


def get_confluence_config(path: str, allow_missing_cookie: bool = False) -> Dict[str, Any]:
    cfg = get_jira_config(path, "Confluence", allow_missing_cookie=allow_missing_cookie)
    data = read_json_file(path)
    config_dir = os.path.dirname(os.path.abspath(path))
    cfg["baseUrl"] = re.sub(r"/wiki$", "", cfg["baseUrl"])  # acepta baseUrl con o sin /wiki
    documents = []
    for d in get_config_value(data, "documents", []) or []:
        file_path = resolve_config_path(get_config_value(d, "file"), config_dir)
        if not file_path:
            continue
        documents.append({
            "file": file_path,
            "title": get_config_value(d, "title", os.path.splitext(os.path.basename(file_path))[0]),
            "space": get_config_value(d, "space"),
            "parentId": get_config_value(d, "parentId"),
        })
    cfg["defaultSpace"] = get_config_value(data, "defaultSpace")
    cfg["defaultParentId"] = get_config_value(data, "defaultParentId")
    cfg["outputDir"] = resolve_config_path(get_config_value(data, "outputDir", "confluence-export"), config_dir)
    cfg["documents"] = documents
    return cfg


def get_confluence_page_url(cfg: Dict[str, Any], page: Dict[str, Any]) -> str:
    webui = get_config_value(page, "_links.webui")
    if webui:
        return "{}/wiki{}".format(cfg["baseUrl"], webui)
    return "{}/wiki/pages/viewpage.action?pageId={}".format(cfg["baseUrl"], page["id"])


def get_confluence_paged(cfg: Dict[str, Any], path: str, query: Optional[Dict[str, Any]] = None, max_results: int = 250) -> List[Any]:
    items: List[Any] = []
    res = call_atlassian_api(cfg, path, query=query)
    while True:
        items.extend(get_config_value(res, "results", []) or [])
        next_link = get_config_value(res, "_links.next")
        if not next_link or len(items) >= max_results:
            break
        res = call_atlassian_api(cfg, next_link)
    return items


def show_confluence_myself(cfg: Dict[str, Any]) -> Dict[str, Any]:
    ui.write_log("Verificando sesion en {}/wiki".format(cfg["baseUrl"]), "Step")
    me = call_atlassian_api(cfg, "/wiki/rest/api/user/current")
    mail = get_config_value(me, "email", "(oculto)")
    account_id = get_config_value(me, "accountId", "?")
    ui.write_log("Conectado como {} <{}> (accountId {})".format(me["displayName"], mail, account_id), "Ok")
    return {"displayName": me["displayName"], "email": mail, "accountId": get_config_value(me, "accountId"), "site": "{}/wiki".format(cfg["baseUrl"])}


def resolve_confluence_space_id(cfg: Dict[str, Any], space: Optional[str]) -> str:
    if not space:
        space = cfg.get("defaultSpace")
    if not space:
        raise UsageError("Falta el espacio (-Space) o 'defaultSpace' en confluence.json.")
    if re.match(r"^\d+$", space):
        return space
    cache_key = "{}::{}".format(cfg["configPath"], space)
    if cache_key not in _SPACE_ID_CACHE:
        res = get_config_value(call_atlassian_api(cfg, "/wiki/api/v2/spaces", query={"keys": space}), "results", []) or []
        if not res:
            raise Exception("No existe el espacio '{}' (o no tienes acceso).".format(space))
        _SPACE_ID_CACHE[cache_key] = res[0]["id"]
    return _SPACE_ID_CACHE[cache_key]


def show_confluence_spaces(cfg: Dict[str, Any]) -> List[Dict[str, Any]]:
    ui.write_log("Espacios de Confluence", "Step")
    return [
        {"key": s["key"], "name": s["name"], "type": get_config_value(s, "type", ""), "id": s["id"]}
        for s in get_confluence_paged(cfg, "/wiki/api/v2/spaces", {"limit": 100, "sort": "name"})
    ]


def show_confluence_pages(cfg: Dict[str, Any], space: Optional[str] = None) -> List[Dict[str, Any]]:
    space_id = resolve_confluence_space_id(cfg, space)
    ui.write_log("Paginas del espacio {}".format(space or cfg.get("defaultSpace")), "Step")
    return [
        {"id": p["id"], "title": p["title"], "parentId": get_config_value(p, "parentId", "")}
        for p in get_confluence_paged(cfg, "/wiki/api/v2/spaces/{}/pages".format(space_id), {"limit": 100, "sort": "title", "status": "current"})
    ]


def show_confluence_children(cfg: Dict[str, Any], page_id: str) -> List[Dict[str, Any]]:
    if not page_id:
        raise UsageError("Falta la pagina (-PageId).")
    page_id = resolve_confluence_page_id(page_id)
    ui.write_log("Paginas hijas de {}".format(page_id), "Step")
    children = get_confluence_paged(cfg, "/wiki/api/v2/pages/{}/children".format(page_id), {"limit": 100})
    if not children:
        ui.write_log("No tiene paginas hijas.", "Warn")
        return []
    return [{"id": c["id"], "title": c["title"]} for c in children]


def search_confluence(cfg: Dict[str, Any], search: Optional[str], space: Optional[str] = None) -> List[Dict[str, Any]]:
    if not search:
        raise UsageError("Falta el texto a buscar (-Search).")
    if re.search(r"[=~]", search):
        cql = search
    else:
        cql = 'type = page AND text ~ "{}"'.format(search.replace('"', '\\"'))
    if space:
        cql = 'space = "{}" AND ({})'.format(space, cql)
    ui.write_log("Buscando: {}".format(cql), "Step")
    res = call_atlassian_api(cfg, "/wiki/rest/api/search", query={"cql": cql, "limit": 50})
    results = get_config_value(res, "results", []) or []
    if not results:
        ui.write_log("Sin resultados.", "Warn")
        return []
    return [
        {
            "id": get_config_value(r, "content.id", ""),
            "title": get_config_value(r, "title", get_config_value(r, "content.title", "")),
            "space": get_config_value(r, "resultGlobalContainer.title", ""),
            "url": "{}/wiki{}".format(cfg["baseUrl"], get_config_value(r, "url", "")),
        }
        for r in results
    ]


def find_confluence_page_by_title(cfg: Dict[str, Any], title: str, space: Optional[str] = None) -> Optional[Dict[str, Any]]:
    space_id = resolve_confluence_space_id(cfg, space)
    res = get_config_value(
        call_atlassian_api(cfg, "/wiki/api/v2/pages", query={"title": title, "space-id": space_id, "status": "current"}), "results", []
    ) or []
    return res[0] if res else None


def resolve_confluence_page_id(ref: Optional[str]) -> Optional[str]:
    if not ref:
        return ref
    ref = ref.strip()
    if re.match(r"^\d+$", ref):
        return ref
    m = re.search(r"[?&]pageId=(\d+)", ref) or re.search(r"/pages/(?:edit-v2/|edit/)?(\d+)(?:[/?#]|$)", ref)
    if m:
        return m.group(1)
    raise UsageError("No se reconoce la pagina '{}': usa el id o la URL de la pagina (.../pages/<id>/...).".format(ref))


def get_confluence_page(cfg: Dict[str, Any], page_id: Optional[str] = None, title: Optional[str] = None, space: Optional[str] = None) -> Dict[str, Any]:
    page_id = resolve_confluence_page_id(page_id)
    if not page_id:
        if not title:
            raise UsageError("Indica la pagina con -PageId o -Title.")
        found = find_confluence_page_by_title(cfg, title, space)
        if not found:
            raise Exception("No existe una pagina '{}' en el espacio {}.".format(title, space or cfg.get("defaultSpace")))
        page_id = found["id"]
    return call_atlassian_api(cfg, "/wiki/api/v2/pages/{}".format(page_id), query={"body-format": "storage"})


def read_confluence_page(cfg: Dict[str, Any], page_id: Optional[str] = None, title: Optional[str] = None, space: Optional[str] = None, out_file: Optional[str] = None, raw: bool = False) -> Dict[str, Any]:
    page = get_confluence_page(cfg, page_id, title, space)
    storage = get_config_value(page, "body.storage.value", "")
    ui.write_log("{}  (id {}, version {})".format(page["title"], page["id"], get_config_value(page, "version.number", "?")), "Step")
    ui.write_log(get_confluence_page_url(cfg, page))
    text = storage if raw else from_confluence_storage(storage)
    result: Dict[str, Any] = {
        "id": page["id"], "title": page["title"], "version": get_config_value(page, "version.number"),
        "url": get_confluence_page_url(cfg, page), "format": "storage" if raw else "markdown", "file": None, "content": text,
    }
    if out_file:
        if out_file == "auto":
            safe = re.sub(r'[\\/:*?"<>|]', "_", page["title"]).strip()
            out_file = os.path.join(cfg["outputDir"], "{}.{}".format(safe, "html" if raw else "md"))
        os.makedirs(os.path.dirname(out_file) or ".", exist_ok=True)
        header = "" if raw else "<!-- Fuente: {} -->\n# {}\n\n".format(get_confluence_page_url(cfg, page), page["title"])
        with open(out_file, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(header + text)
        ui.write_log("Guardado en {}".format(out_file), "Ok")
        result["file"] = out_file
    return result


def _page_result(cfg: Dict[str, Any], page: Dict[str, Any], operation: str) -> Dict[str, Any]:
    return {"operation": operation, "id": page["id"], "title": page["title"], "version": get_config_value(page, "version.number"), "url": get_confluence_page_url(cfg, page)}


def new_confluence_page(cfg: Dict[str, Any], title: str, space: Optional[str], parent_id: Optional[str], storage: str) -> Optional[Dict[str, Any]]:
    if not title:
        raise UsageError("Falta el titulo (-Title).")
    parent_id = resolve_confluence_page_id(parent_id or cfg.get("defaultParentId"))
    if parent_id and not space:
        space_id = call_atlassian_api(cfg, "/wiki/api/v2/pages/{}".format(parent_id))["spaceId"]
    else:
        space_id = resolve_confluence_space_id(cfg, space)
    body: Dict[str, Any] = {"spaceId": space_id, "status": "current", "title": title, "body": {"representation": "storage", "value": storage}}
    if parent_id:
        body["parentId"] = parent_id
    page = call_atlassian_api(cfg, "/wiki/api/v2/pages", method="POST", body=body)
    if page:
        ui.write_log("Pagina creada: {}  ->  {}".format(title, get_confluence_page_url(cfg, page)), "Ok")
        return _page_result(cfg, page, "created")
    return None


def update_confluence_page(cfg: Dict[str, Any], page: Dict[str, Any], storage: str, append: bool = False, new_title: Optional[str] = None, version_message: str = "Actualizado desde scripts-ps1") -> Optional[Dict[str, Any]]:
    if not get_config_value(page, "body.storage.value"):
        page = call_atlassian_api(cfg, "/wiki/api/v2/pages/{}".format(page["id"]), query={"body-format": "storage"})
    value = (get_config_value(page, "body.storage.value", "") + storage) if append else storage
    body = {
        "id": page["id"], "status": "current", "title": new_title or page["title"],
        "body": {"representation": "storage", "value": value},
        "version": {"number": int(get_config_value(page, "version.number")) + 1, "message": version_message},
    }
    updated = call_atlassian_api(cfg, "/wiki/api/v2/pages/{}".format(page["id"]), method="PUT", body=body)
    if updated:
        modo = "contenido agregado al final" if append else "contenido reemplazado"
        ui.write_log("Pagina actualizada ({}, version {}): {}".format(modo, body["version"]["number"], get_confluence_page_url(cfg, updated)), "Ok")
        return _page_result(cfg, updated, "appended" if append else "updated")
    return None


def publish_confluence_document(cfg: Dict[str, Any], input_file: Optional[str], content: Optional[str], title: Optional[str], space: Optional[str], parent_id: Optional[str], append: bool = False) -> Optional[Dict[str, Any]]:
    if not title and input_file:
        title = os.path.splitext(os.path.basename(input_file))[0]
    if not title:
        raise UsageError("Falta el titulo (-Title).")
    storage = get_confluence_body_from_input(input_file, content)
    existing = find_confluence_page_by_title(cfg, title, space)
    if existing:
        ui.write_log("Actualizando '{}' (id {})".format(title, existing["id"]), "Step")
        return update_confluence_page(cfg, existing, storage, append=append)
    ui.write_log("Creando '{}'".format(title), "Step")
    return new_confluence_page(cfg, title, space, parent_id, storage)


def publish_confluence_documents(cfg: Dict[str, Any]) -> List[Dict[str, Any]]:
    documents = cfg.get("documents", [])
    if not documents:
        ui.write_log("confluence.json no tiene 'documents'.", "Warn")
        return []
    failed = []
    published = []
    for d in documents:
        try:
            published.append(publish_confluence_document(cfg, d["file"], None, d["title"], d.get("space"), d.get("parentId")))
        except Exception as exc:
            ui.write_log("{}: {}".format(d["title"], exc), "Error")
            failed.append(d["title"])
    if failed:
        raise Exception("No se pudieron publicar: {}".format(", ".join(failed)))
    return published


def add_confluence_comment(cfg: Dict[str, Any], page_id: Optional[str], title: Optional[str], space: Optional[str], content: Optional[str]) -> Optional[Dict[str, Any]]:
    if not content:
        raise UsageError("Falta el comentario (-Content).")
    resolved_id = resolve_confluence_page_id(page_id) if page_id else get_confluence_page(cfg, title=title, space=space)["id"]
    res = call_atlassian_api(cfg, "/wiki/api/v2/footer-comments", method="POST", body={
        "pageId": resolved_id, "body": {"representation": "storage", "value": to_confluence_storage(content)},
    })
    if res:
        ui.write_log("Comentario agregado en la pagina {}.".format(resolved_id), "Ok")
        return {"pageId": resolved_id, "commentId": res["id"]}
    return None
