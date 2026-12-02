"""Jira: sesion, tickets, subtareas, campos, busqueda y comentarios. Equivalente a
lib/atlassian/JiraIssues.ps1, JiraFields.ps1 y JiraSearch.ps1."""

from typing import Any, Dict, List, Optional

from devtool.core import ui
from devtool.atlassian.http import call_atlassian_api
from devtool.core.config import get_config_value
from devtool.core.errors import UsageError
from devtool.atlassian.jira_markdown import to_jira_adf

_MYSELF_CACHE: Dict[str, Any] = {}
_FIELDS_CACHE: Dict[str, List[Any]] = {}


def get_jira_myself(cfg: Dict[str, Any]) -> Dict[str, Any]:
    key = cfg["configPath"]
    if key not in _MYSELF_CACHE:
        _MYSELF_CACHE[key] = call_atlassian_api(cfg, "/rest/api/3/myself")
    return _MYSELF_CACHE[key]


def show_jira_myself(cfg: Dict[str, Any]) -> Dict[str, Any]:
    ui.write_log("Verificando sesion en {}".format(cfg["baseUrl"]), "Step")
    me = get_jira_myself(cfg)
    mail = get_config_value(me, "emailAddress", "(oculto)")
    ui.write_log("Conectado como {} <{}> (accountId {})".format(me["displayName"], mail, me["accountId"]), "Ok")
    if cfg.get("email") and mail != "(oculto)" and mail != cfg["email"]:
        ui.write_log("La cookie pertenece a {}, no a {}.".format(mail, cfg["email"]), "Warn")
    expires_at = cfg.get("cookieExpiresAt")
    expires_iso = None
    if expires_at:
        from datetime import datetime, timezone

        left = expires_at - datetime.now(timezone.utc)
        level = "Warn" if left.total_seconds() < 24 * 3600 else "Info"
        ui.write_log(
            "La cookie vence el {} ({}).".format(expires_at.astimezone().strftime("%Y-%m-%d %H:%M"), ui.format_relative_time(left)),
            level,
        )
        expires_iso = expires_at.isoformat()
    return {"displayName": me["displayName"], "email": mail, "accountId": me["accountId"], "site": cfg["baseUrl"], "cookieExpiresAt": expires_iso}


def get_jira_issue(cfg: Dict[str, Any], key: str, fields: str = "summary,status,issuetype,project,subtasks,parent") -> Dict[str, Any]:
    return call_atlassian_api(cfg, "/rest/api/3/issue/{}".format(key.strip().upper()), query={"fields": fields})


def get_jira_subtask_keys(cfg: Dict[str, Any], key: str) -> List[str]:
    issue = get_jira_issue(cfg, key, "subtasks")
    return [s["key"] for s in get_config_value(issue, "fields.subtasks", []) or []]


def show_jira_subtasks(cfg: Dict[str, Any], issues: List[str]) -> List[Dict[str, Any]]:
    if not issues:
        raise UsageError("Falta el ticket (-Issue).")
    result = []
    for key in issues:
        i = get_jira_issue(cfg, key)
        fields = i["fields"]
        ui.write_log("{} [{} | {}] {}".format(i["key"], fields["issuetype"]["name"], fields["status"]["name"], fields["summary"]), "Step")
        ui.write_log("{}/browse/{}".format(cfg["baseUrl"], i["key"]))
        subs = [
            {
                "key": s["key"],
                "type": get_config_value(s, "fields.issuetype.name", ""),
                "status": get_config_value(s, "fields.status.name", ""),
                "priority": get_config_value(s, "fields.priority.name", ""),
                "summary": get_config_value(s, "fields.summary", ""),
            }
            for s in fields.get("subtasks", [])
        ]
        if not subs:
            ui.write_log("Sin subtareas.", "Warn")
        result.append({
            "key": i["key"], "summary": fields["summary"], "status": fields["status"]["name"], "type": fields["issuetype"]["name"],
            "url": "{}/browse/{}".format(cfg["baseUrl"], i["key"]), "subtasks": subs,
        })
    return result


def get_jira_subtask_type_id(cfg: Dict[str, Any], project_key: str) -> str:
    types: List[Dict[str, Any]] = []
    try:
        meta = call_atlassian_api(cfg, "/rest/api/3/issue/createmeta/{}/issuetypes".format(project_key), query={"maxResults": 100})
        types = get_config_value(meta, "issueTypes", get_config_value(meta, "values", [])) or []
    except Exception:
        types = call_atlassian_api(cfg, "/rest/api/3/issuetype") or []
    subtask_types = [t for t in types if t.get("subtask") is True]
    wanted = cfg.get("subtaskIssueType")
    if wanted:
        subtask_types = [t for t in subtask_types if t.get("name") == wanted or t.get("id") == wanted]
    if not subtask_types:
        wanted_msg = " llamado '{}'".format(wanted) if wanted else ""
        raise Exception("El proyecto {} no tiene un tipo de subtarea{} disponible.".format(project_key, wanted_msg))
    return subtask_types[0]["id"]


def resolve_jira_account_id(cfg: Dict[str, Any], user: Optional[str]) -> Optional[str]:
    if not user:
        return None
    if user == "me":
        return get_jira_myself(cfg)["accountId"]
    if "@" in user:
        found = call_atlassian_api(cfg, "/rest/api/3/user/search", query={"query": user}) or []
        if not found:
            raise Exception("No se encontro el usuario {} en Jira.".format(user))
        return found[0]["accountId"]
    return user


def new_jira_subtask(cfg: Dict[str, Any], parent: str, summary: List[str], description: Optional[str], assignee: Optional[str], summary_file: Optional[str] = None) -> List[Dict[str, Any]]:
    if not parent:
        raise UsageError("Falta el ticket padre (-Issue).")
    values = [s.strip() for s in (summary or []) if s and s.strip()]
    if summary_file:
        from devtool.core.config import read_value_file

        values += read_value_file(summary_file, "resumenes")
    if not values:
        raise UsageError("Falta el resumen de la subtarea (-Summary o -SummaryFile).")

    p = get_jira_issue(cfg, parent, "project,issuetype,summary")
    if p["fields"]["issuetype"].get("subtask"):
        raise Exception("{} ya es una subtarea; Jira no permite subtareas de subtareas.".format(p["key"]))
    project_key = p["fields"]["project"]["key"]
    type_id = get_jira_subtask_type_id(cfg, project_key)
    account_id = resolve_jira_account_id(cfg, assignee)

    ui.write_log("Creando {} subtarea(s) en {} - {}".format(len(values), p["key"], p["fields"]["summary"]), "Step")
    created = []
    for s in values:
        fields: Dict[str, Any] = {
            "project": {"key": project_key}, "parent": {"key": p["key"]}, "issuetype": {"id": type_id}, "summary": s.strip(),
        }
        if description:
            fields["description"] = to_jira_adf(description)
        if account_id:
            fields["assignee"] = {"accountId": account_id}
        res = call_atlassian_api(cfg, "/rest/api/3/issue", method="POST", body={"fields": fields})
        if res:
            url = "{}/browse/{}".format(cfg["baseUrl"], res["key"])
            ui.write_log("{} creada: {}  ->  {}".format(res["key"], s.strip(), url), "Ok")
            created.append({"key": res["key"], "summary": s.strip(), "url": url})
    return created


def get_jira_field_list(cfg: Dict[str, Any]) -> List[Any]:
    key = cfg["configPath"]
    if key not in _FIELDS_CACHE:
        _FIELDS_CACHE[key] = call_atlassian_api(cfg, "/rest/api/3/field") or []
    return _FIELDS_CACHE[key]


def show_jira_fields(cfg: Dict[str, Any], filter_text: Optional[str] = None) -> List[Dict[str, Any]]:
    fields = get_jira_field_list(cfg)
    if filter_text:
        f = filter_text.lower()
        fields = [x for x in fields if f in x["name"].lower() or f in x["id"].lower()]
    rows = sorted(fields, key=lambda x: x["name"])
    return [
        {"id": x["id"], "name": x["name"], "type": get_config_value(x, "schema.type", ""), "items": get_config_value(x, "schema.items", "")}
        for x in rows
    ]


def resolve_jira_field(cfg: Dict[str, Any], field: str) -> Dict[str, Any]:
    fields = get_jira_field_list(cfg)
    by_id = [f for f in fields if f["id"] == field]
    if by_id:
        return by_id[0]
    by_name = [f for f in fields if f["name"] == field]
    if len(by_name) == 1:
        return by_name[0]
    if len(by_name) > 1:
        raise Exception("Hay varios campos llamados '{}': {}. Usa el id.".format(field, ", ".join(f["id"] for f in by_name)))
    raise Exception("No existe el campo '{}'. Usa la accion Fields para buscarlo.".format(field))


def to_jira_field_value(cfg: Dict[str, Any], field_meta: Dict[str, Any], value: str) -> Any:
    ftype = get_config_value(field_meta, "schema.type", "")
    items = get_config_value(field_meta, "schema.items", "")
    system = get_config_value(field_meta, "schema.system", "")
    custom = get_config_value(field_meta, "schema.custom", "") or ""
    value_list = [v.strip() for v in value.split(",") if v.strip()]

    if ftype == "string":
        if system in ("description", "environment") or "textarea" in custom:
            return to_jira_adf(value)
        return value
    if ftype == "number":
        return float(value)
    if ftype == "option":
        return {"value": value}
    if ftype == "user":
        return {"accountId": resolve_jira_account_id(cfg, value)}
    if ftype in ("priority", "resolution", "version", "component", "securitylevel"):
        return {"name": value}
    if ftype == "array":
        if items == "string":
            converted = value_list
        elif items == "option":
            converted = [{"value": v} for v in value_list]
        elif items == "user":
            converted = [{"accountId": resolve_jira_account_id(cfg, v)} for v in value_list]
        else:
            converted = [{"name": v} for v in value_list]
        return converted
    return value


def resolve_jira_targets(cfg: Dict[str, Any], issue: List[str], target: str = "Issue") -> List[str]:
    if not issue:
        raise Exception("Falta el ticket (-Issue).")
    if target not in ("Issue", "Subtasks", "All"):
        raise Exception("-Target debe ser Issue, Subtasks o All.")
    keys: List[str] = []
    for key in issue:
        k = key.strip().upper()
        if target in ("Issue", "All"):
            keys.append(k)
        if target in ("Subtasks", "All"):
            keys.extend(get_jira_subtask_keys(cfg, k))
    unique_keys = list(dict.fromkeys(keys))
    if not unique_keys:
        raise Exception("No hay tickets sobre los que operar (el ticket no tiene subtareas?).")
    return unique_keys


def set_jira_field(cfg: Dict[str, Any], issue: List[str], field: str, value: Optional[str], value_json: Optional[str], target: str = "Issue") -> Dict[str, Any]:
    import json as json_mod

    if not field:
        raise UsageError("Falta el campo (-Field).")
    if not value and not value_json:
        raise UsageError("Falta el valor (-Value). Para vaciar el campo usa -ValueJson 'null'.")
    meta = resolve_jira_field(cfg, field)
    if meta["id"] == "status":
        raise Exception("El estado no se edita como campo: se cambia con una transicion del workflow.")

    if value_json:
        converted = json_mod.loads(value_json)
        if value_json.strip().startswith("["):
            converted = list(converted)
    else:
        converted = to_jira_field_value(cfg, meta, value)
    keys = resolve_jira_targets(cfg, issue, target)
    ui.write_log("Actualizando '{}' ({}) en {}".format(meta["name"], meta["id"], ", ".join(keys)), "Step")
    updated = []
    for key in keys:
        call_atlassian_api(cfg, "/rest/api/3/issue/{}".format(key), method="PUT", body={"fields": {meta["id"]: converted}})
        url = "{}/browse/{}".format(cfg["baseUrl"], key)
        ui.write_log("{} actualizado.  ->  {}".format(key, url), "Ok")
        updated.append({"key": key, "url": url})
    return {"field": meta["id"], "fieldName": meta["name"], "issues": updated}


def add_jira_comment(cfg: Dict[str, Any], issue: List[str], comment: Optional[str], target: str = "Issue") -> List[Dict[str, Any]]:
    if not comment:
        raise UsageError("Falta el comentario (-Comment).")
    keys = resolve_jira_targets(cfg, issue, target)
    ui.write_log("Comentando en {}".format(", ".join(keys)), "Step")
    body = {"body": to_jira_adf(comment)}
    done = []
    for key in keys:
        res = call_atlassian_api(cfg, "/rest/api/3/issue/{}/comment".format(key), method="POST", body=body)
        if res:
            url = "{}/browse/{}?focusedCommentId={}".format(cfg["baseUrl"], key, res["id"])
            ui.write_log("Comentario agregado en {}  ->  {}".format(key, url), "Ok")
            done.append({"issue": key, "commentId": res["id"], "url": url})
    return done


def get_jira_search_jql(jql: Optional[str], issue_type: Optional[str], project: Optional[str], status: Optional[str]) -> str:
    if jql:
        return jql

    def quote(v: str) -> str:
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'

    where = []
    if project:
        where.append("project = {}".format(quote(project)))
    if issue_type:
        where.append("issuetype = {}".format(quote(issue_type)))
    if status:
        where.append("status = {}".format(quote(status)))
    if not where:
        raise UsageError("Indica -Jql, o al menos uno de -Type, -Project o -Status.")
    return " AND ".join(where) + " ORDER BY updated DESC"


def find_jira_issues(cfg: Dict[str, Any], jql: str, max_results: int = 50) -> List[Dict[str, Any]]:
    fields = "summary,status,issuetype,assignee,parent,subtasks,updated"
    issues: List[Dict[str, Any]] = []
    token = None
    while True:
        query: Dict[str, Any] = {"jql": jql, "fields": fields, "maxResults": min(100, max_results - len(issues))}
        if token:
            query["nextPageToken"] = token
        page = call_atlassian_api(cfg, "/rest/api/3/search/jql", query=query)
        issues.extend(page.get("issues", []))
        token = get_config_value(page, "nextPageToken")
        if not token or len(issues) >= max_results:
            break
    return [
        {
            "key": i["key"],
            "type": get_config_value(i, "fields.issuetype.name", ""),
            "status": get_config_value(i, "fields.status.name", ""),
            "summary": get_config_value(i, "fields.summary", ""),
            "assignee": get_config_value(i, "fields.assignee.displayName"),
            "parent": get_config_value(i, "fields.parent.key"),
            "subtasks": len(get_config_value(i, "fields.subtasks", []) or []),
            "updated": get_config_value(i, "fields.updated"),
            "url": "{}/browse/{}".format(cfg["baseUrl"], i["key"]),
        }
        for i in issues
    ]


def show_jira_search(cfg: Dict[str, Any], jql: Optional[str], issue_type: Optional[str], project: Optional[str], status: Optional[str], max_results: int = 50) -> List[Dict[str, Any]]:
    query = get_jira_search_jql(jql, issue_type, project, status)
    ui.write_log("JQL: {}".format(query), "Step")
    rows = find_jira_issues(cfg, query, max_results)
    if not rows:
        ui.write_log("No hay tickets para esa busqueda.", "Warn")
    else:
        ui.write_log("{} ticket(s).".format(len(rows)), "Ok")
    return rows
