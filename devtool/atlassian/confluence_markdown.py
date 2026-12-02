"""Conversion Markdown <-> formato de almacenamiento (storage) de Confluence. Equivalente a
lib/atlassian/ConfluenceMarkdown.ps1. Mismo Markdown que Jira (jira_markdown.py): titulos,
```lenguaje, :::info/note/warning/success/error ... :::, tablas (|---| = encabezado), listas,
---, **negrita**, *cursiva*, `codigo`, [texto](url), {status:TEXTO|color}.
"""

import base64
import html
import os
import re
from typing import List, Optional

# Paneles: tipo de Jira/Markdown -> macro de Confluence (info azul, tip verde, note amarillo, warning rojo)
_PANEL_MACROS = {"info": "info", "success": "tip", "note": "note", "warning": "note", "error": "warning"}
_PANEL_FROM_MACRO = {"info": "info", "tip": "success", "note": "note", "warning": "error"}
_STATUS_COLOURS = {"neutral": "Grey", "purple": "Purple", "blue": "Blue", "red": "Red", "yellow": "Yellow", "green": "Green"}
_CODE_LANGUAGES = {
    "ps1": "powershell", "pwsh": "powershell", "powershell": "powershell", "sh": "bash", "bash": "bash", "shell": "bash",
    "json": "js", "js": "js", "javascript": "js", "ts": "js", "java": "java", "sql": "sql", "xml": "xml", "html": "xml",
    "yaml": "yaml", "yml": "yaml", "python": "py", "py": "py", "cs": "csharp", "csharp": "csharp", "properties": "text",
    "text": "text", "kotlin": "kotlin", "groovy": "groovy", "css": "css", "diff": "diff",
}


def to_storage_inline(text: str) -> str:
    saved: List[str] = []

    def keep(fragment: str) -> str:
        saved.append(fragment)
        return "@@KEEP{}@@".format(len(saved) - 1)

    text = re.sub(r"`([^`]+)`", lambda m: keep("<code>" + html.escape(m.group(1)) + "</code>"), text)

    def status_sub(m):
        colour = _STATUS_COLOURS.get((m.group(2) or "").lower(), "Grey")
        title = html.escape(m.group(1).strip())
        return keep(
            '<ac:structured-macro ac:name="status"><ac:parameter ac:name="title">{}</ac:parameter>'
            '<ac:parameter ac:name="colour">{}</ac:parameter></ac:structured-macro>'.format(title, colour)
        )

    text = re.sub(r"\{status:([^}|]+)(?:\|(\w+))?\}", status_sub, text)
    text = html.escape(text)
    text = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", r'<a href="\2">\1</a>', text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", text)
    text = re.sub(r"@@KEEP(\d+)@@", lambda m: saved[int(m.group(1))], text)
    return text


def to_storage_blocks(lines: List[str]) -> str:
    out: List[str] = []
    para: List[str] = []
    list_type: Optional[str] = None

    def flush_para():
        if para:
            out.append("<p>" + "<br />".join(to_storage_inline(p) for p in para) + "</p>")
            para.clear()

    def close_list():
        nonlocal list_type
        if list_type:
            out.append("</{}>".format(list_type))
            list_type = None

    i = 0
    n = len(lines)
    while i < n:
        line = lines[i]

        m = re.match(r"^\s*```\s*([\w#+.-]*)\s*$", line)
        if m:
            flush_para()
            close_list()
            lang = m.group(1).lower()
            code: List[str] = []
            i += 1
            while i < n and not re.match(r"^\s*```\s*$", lines[i]):
                code.append(lines[i])
                i += 1
            lang_param = ""
            if lang in _CODE_LANGUAGES:
                lang_param = '<ac:parameter ac:name="language">{}</ac:parameter>'.format(_CODE_LANGUAGES[lang])
            body = "\n".join(code).replace("]]>", "]]]]><![CDATA[>")
            out.append(
                '<ac:structured-macro ac:name="code">{}<ac:plain-text-body><![CDATA[{}]]></ac:plain-text-body>'
                "</ac:structured-macro>".format(lang_param, body)
            )
            i += 1
            continue

        m = re.match(r"^\s*:::\s*(\w+)\s*$", line)
        if m and m.group(1).lower() in _PANEL_MACROS:
            flush_para()
            close_list()
            macro = _PANEL_MACROS[m.group(1).lower()]
            inner: List[str] = []
            i += 1
            while i < n and not re.match(r"^\s*:::\s*$", lines[i]):
                inner.append(lines[i])
                i += 1
            out.append(
                '<ac:structured-macro ac:name="{}"><ac:rich-text-body>{}</ac:rich-text-body>'
                "</ac:structured-macro>".format(macro, to_storage_blocks(inner))
            )
            i += 1
            continue

        if re.match(r"^\s*$", line):
            flush_para()
            close_list()
            i += 1
            continue

        m = re.match(r"^(#{1,6})\s+(.+?)\s*#*\s*$", line)
        if m:
            flush_para()
            close_list()
            level = len(m.group(1))
            out.append("<h{0}>{1}</h{0}>".format(level, to_storage_inline(m.group(2))))
            i += 1
            continue

        if re.match(r"^\s*(-{3,}|\*{3,}|_{3,})\s*$", line):
            flush_para()
            close_list()
            out.append("<hr />")
            i += 1
            continue

        if re.match(r"^\s*\|", line):
            flush_para()
            close_list()
            rows = []
            while i < n and re.match(r"^\s*\|", lines[i]):
                rows.append(lines[i])
                i += 1
            out.append("<table><tbody>")
            header = len(rows) > 1 and bool(re.match(r"^\s*\|?\s*:?-{2,}", rows[1]))
            for r, row in enumerate(rows):
                if header and r == 1:
                    continue
                cells = re.split(r"(?<!\\)\|(?![^{]*\})", re.sub(r"^\||\|$", "", row.strip()))
                tag = "th" if (header and r == 0) else "td"
                out.append(
                    "<tr>"
                    + "".join(
                        "<{0}>{1}</{0}>".format(tag, to_storage_inline(re.sub(r"\\\|", "|", c.strip())))
                        for c in cells
                    )
                    + "</tr>"
                )
            out.append("</tbody></table>")
            continue

        m = re.match(r"^\s*>\s?(.*)$", line)
        if m:
            flush_para()
            close_list()
            out.append("<blockquote><p>{}</p></blockquote>".format(to_storage_inline(m.group(1))))
            i += 1
            continue

        m = re.match(r"^\s*([-*+]|\d+[.)])\s+(.*)$", line)
        if m:
            flush_para()
            marker, item = m.group(1), m.group(2)
            item_type = "ol" if re.search(r"\d", marker) else "ul"
            if list_type != item_type:
                close_list()
                out.append("<{}>".format(item_type))
                list_type = item_type
            out.append("<li>{}</li>".format(to_storage_inline(item)))
            i += 1
            continue

        close_list()
        para.append(line.strip())
        i += 1

    flush_para()
    close_list()
    return "".join(out)


def to_confluence_storage(markdown: str) -> str:
    return to_storage_blocks(markdown.replace("\r\n", "\n").split("\n"))


def from_confluence_storage(storage: str) -> str:
    t = storage

    def code_sub(m):
        attrs = m.group(1)
        lang_m = re.search(r'<ac:parameter ac:name="language">([^<]+)</ac:parameter>', attrs)
        lang = lang_m.group(1) if lang_m else ""
        b64 = base64.b64encode(m.group(2).encode("utf-8")).decode("ascii")
        return "\n```{}\n@@B64:{}@@\n```\n".format(lang, b64)

    t = re.sub(
        r'<ac:structured-macro ac:name="code"[^>]*>(.*?)<ac:plain-text-body><!\[CDATA\[(.*?)\]\]></ac:plain-text-body>\s*</ac:structured-macro>',
        code_sub, t, flags=re.S,
    )

    def status_sub(m):
        body = m.group(1)
        title_m = re.search(r'<ac:parameter ac:name="title">([^<]*)</ac:parameter>', body)
        colour_m = re.search(r'<ac:parameter ac:name="colour">([^<]*)</ac:parameter>', body)
        title = title_m.group(1) if title_m else ""
        colour = (colour_m.group(1) if colour_m else "grey").lower()
        color = "neutral" if colour == "grey" else colour
        return "{{status:{}|{}}}".format(title, color)

    t = re.sub(r'<ac:structured-macro ac:name="status"[^>]*>(.*?)</ac:structured-macro>', status_sub, t, flags=re.S)

    def panel_sub(m):
        macro, body = m.group(1), m.group(2)
        return "\n:::{}\n{}\n:::\n".format(_PANEL_FROM_MACRO.get(macro, macro), body)

    t = re.sub(
        r'<ac:structured-macro ac:name="(info|tip|note|warning)"[^>]*>.*?<ac:rich-text-body>(.*?)</ac:rich-text-body>\s*</ac:structured-macro>',
        panel_sub, t, flags=re.S,
    )
    t = re.sub(r"<h([1-6])[^>]*>(.*?)</h\1>", lambda m: "\n" + "#" * int(m.group(1)) + " " + m.group(2) + "\n", t)
    t = re.sub(r"<li[^>]*>", "\n- ", t)
    t = re.sub(r"</(ul|ol)>", "\n", t)

    def row_sub(m):
        cells = re.findall(r"<t([hd])[^>]*>(.*?)</t\1>", m.group(1), flags=re.S)
        row = "\n| " + " | ".join(re.sub(r"</?p>", "", c[1]) for c in cells) + " |"
        if cells and cells[0][0] == "h":
            row += "\n|" + "---|" * len(cells)
        return row

    t = re.sub(r"<tr[^>]*>(.*?)</tr>", row_sub, t, flags=re.S)
    t = t.replace("</table>", "\n\n")
    t = re.sub(r"<br\s*/?>", "\n", t)
    t = t.replace("</p>", "\n")
    t = re.sub(r"<hr\s*/?>", "\n---\n", t)
    t = re.sub(r"</?(strong|b)>", "**", t)
    t = re.sub(r"</?(em|i)>", "*", t)
    t = re.sub(r"</?code>", "`", t)
    t = re.sub(r'<a [^>]*href="([^"]+)"[^>]*>(.*?)</a>', r"[\2](\1)", t)
    t = re.sub(r"<[^>]+>", "", t)
    t = html.unescape(t)
    t = re.sub(r"@@B64:([A-Za-z0-9+/=]*)@@", lambda m: base64.b64decode(m.group(1)).decode("utf-8"), t)
    return re.sub(r"\n{3,}", "\n\n", t).strip()


def get_confluence_body_from_input(input_file: Optional[str], content: Optional[str]) -> str:
    if input_file:
        if not os.path.exists(input_file):
            raise Exception("No existe el archivo: {}".format(input_file))
        with open(input_file, "r", encoding="utf-8") as fh:
            raw = fh.read()
        ext = os.path.splitext(input_file)[1].lower()
        if ext in (".html", ".htm", ".xml"):
            return raw
        # Archivo bajado con "Read -OutFile": el comentario de la fuente y el "# Titulo" no son parte del cuerpo
        raw = re.sub(r"^﻿?<!-- Fuente: [^\r\n]*-->\r?\n# [^\r\n]*\r?\n(\r?\n)?", "", raw)
        return to_confluence_storage(raw)
    if content:
        return to_confluence_storage(content.replace("\\n", "\n"))
    raise Exception("Falta el contenido (-InputFile con un .md/.txt/.html o -Content).")
