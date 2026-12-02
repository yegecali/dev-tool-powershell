"""Markdown -> Atlassian Document Format (ADF), el formato de description y comentarios en la API
v3 de Jira. Equivalente a lib/atlassian/JiraMarkdown.ps1.

Bloques:  # a ###### titulos | ```lenguaje ... ``` codigo | :::info ... ::: panel (info, note,
          warning, success, error) | tablas "| a | b |" (con "|---|" la primera fila es
          encabezado) | listas "- x" y "1. x" | "---" separador | lineas seguidas = un parrafo con
          saltos de linea; linea en blanco = otro.
En linea: **negrita**, *cursiva*, `codigo`, [texto](url) y {status:TEXTO} o {status:TEXTO|color}
          (color: neutral, purple, blue, red, yellow, green).
"""

import re
from typing import Any, Dict, List

_PANEL_TYPES = ("info", "note", "warning", "success", "error")
_STATUS_COLORS = ("neutral", "purple", "blue", "red", "yellow", "green")

_INLINE_PATTERN = re.compile(
    r"\{status:(?P<st>[^}|]+)(\|(?P<sc>\w+))?\}"
    r"|\*\*(?P<b>.+?)\*\*"
    r"|`(?P<c>[^`]+)`"
    r"|\[(?P<lt>[^\]]+)\]\((?P<lu>[^)\s]+)\)"
    r"|(?<![\w*])\*(?P<i>[^*\s][^*]*?)\*(?![\w*])"
)


def to_adf_inline(text: str) -> List[Dict[str, Any]]:
    nodes: List[Dict[str, Any]] = []
    pos = 0
    for m in _INLINE_PATTERN.finditer(text):
        if m.start() > pos:
            nodes.append({"type": "text", "text": text[pos:m.start()]})
        if m.group("st") is not None:
            color = (m.group("sc") or "").lower()
            if color not in _STATUS_COLORS:
                color = "neutral"
            nodes.append({"type": "status", "attrs": {"text": m.group("st").strip(), "color": color}})
        elif m.group("b") is not None:
            nodes.append({"type": "text", "text": m.group("b"), "marks": [{"type": "strong"}]})
        elif m.group("c") is not None:
            nodes.append({"type": "text", "text": m.group("c"), "marks": [{"type": "code"}]})
        elif m.group("lt") is not None:
            nodes.append({"type": "text", "text": m.group("lt"), "marks": [{"type": "link", "attrs": {"href": m.group("lu")}}]})
        else:
            nodes.append({"type": "text", "text": m.group("i"), "marks": [{"type": "em"}]})
        pos = m.end()
    if pos < len(text):
        nodes.append({"type": "text", "text": text[pos:]})
    return nodes


def _new_paragraph(lines: List[str]) -> Dict[str, Any]:
    content: List[Dict[str, Any]] = []
    for i, line in enumerate(lines):
        content.extend(to_adf_inline(line))
        if i < len(lines) - 1:
            content.append({"type": "hardBreak"})
    return {"type": "paragraph", "content": content} if content else {"type": "paragraph"}


def _split_table_row(line: str) -> List[str]:
    cells = line.strip()
    if cells.startswith("|"):
        cells = cells[1:]
    if cells.endswith("|"):
        cells = cells[:-1]
    return [c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|(?![^{]*\})", cells)]


def _new_table(lines: List[str]) -> Dict[str, Any]:
    has_header = len(lines) > 1 and bool(re.match(r"^\s*\|?\s*:?-{3,}", lines[1]))
    rows = []
    for r, line in enumerate(lines):
        if has_header and r == 1:
            continue
        cell_type = "tableHeader" if (has_header and r == 0) else "tableCell"
        cells = [{"type": cell_type, "content": [_new_paragraph([c])]} for c in _split_table_row(line)]
        rows.append({"type": "tableRow", "content": cells})
    return {"type": "table", "attrs": {"isNumberColumnEnabled": False, "layout": "default"}, "content": rows}


def _new_list(lines: List[str], ordered: bool) -> Dict[str, Any]:
    items = []
    for line in lines:
        text = re.sub(r"^\s*([-*+]|\d+[.)])\s+", "", line)
        items.append({"type": "listItem", "content": [_new_paragraph([text])]})
    return {"type": "orderedList" if ordered else "bulletList", "content": items}


def to_adf_blocks(lines: List[str]) -> List[Dict[str, Any]]:
    blocks: List[Dict[str, Any]] = []
    para: List[str] = []

    def flush():
        if para:
            blocks.append(_new_paragraph(list(para)))
            para.clear()

    i = 0
    n = len(lines)
    while i < n:
        line = lines[i]
        m = re.match(r"^\s*```\s*([\w#+.-]*)\s*$", line)
        if m:
            flush()
            lang = m.group(1)
            code: List[str] = []
            i += 1
            while i < n and not re.match(r"^\s*```\s*$", lines[i]):
                code.append(lines[i])
                i += 1
            node: Dict[str, Any] = {"type": "codeBlock", "attrs": {}}
            if lang:
                node["attrs"]["language"] = lang
            if code:
                node["content"] = [{"type": "text", "text": "\n".join(code)}]
            blocks.append(node)
            i += 1
            continue

        m = re.match(r"^\s*:::\s*(\w+)\s*$", line)
        if m and m.group(1).lower() in _PANEL_TYPES:
            flush()
            panel_type = m.group(1).lower()
            inner: List[str] = []
            i += 1
            while i < n and not re.match(r"^\s*:::\s*$", lines[i]):
                inner.append(lines[i])
                i += 1
            content = to_adf_blocks(inner)
            if not content:
                content = [{"type": "paragraph"}]
            blocks.append({"type": "panel", "attrs": {"panelType": panel_type}, "content": content})
            i += 1
            continue

        m = re.match(r"^(#{1,6})\s+(.+)$", line)
        if m:
            flush()
            blocks.append({"type": "heading", "attrs": {"level": len(m.group(1))}, "content": to_adf_inline(m.group(2).strip())})
            i += 1
            continue

        if re.match(r"^\s*(-{3,}|\*{3,})\s*$", line):
            flush()
            blocks.append({"type": "rule"})
            i += 1
            continue

        if re.match(r"^\s*\|.*\|\s*$", line):
            flush()
            rows = []
            while i < n and re.match(r"^\s*\|.*\|\s*$", lines[i]):
                rows.append(lines[i])
                i += 1
            blocks.append(_new_table(rows))
            continue

        if re.match(r"^\s*([-*+]|\d+[.)])\s+\S", line):
            flush()
            ordered = bool(re.match(r"^\s*\d+[.)]\s", line))
            pattern = r"^\s*\d+[.)]\s+\S" if ordered else r"^\s*[-*+]\s+\S"
            items = []
            while i < n and re.match(pattern, lines[i]):
                items.append(lines[i])
                i += 1
            blocks.append(_new_list(items, ordered))
            continue

        if not line.strip():
            flush()
            i += 1
            continue

        para.append(line)
        i += 1

    flush()
    return blocks


def to_jira_adf(text: str) -> Dict[str, Any]:
    normalized = text.replace("\\n", "\n").replace("\r\n", "\n")
    return {"type": "doc", "version": 1, "content": to_adf_blocks(normalized.split("\n"))}
