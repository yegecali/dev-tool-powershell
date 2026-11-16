---
name: atlassian-markdown
description: Formato Markdown que dev-tool convierte a descripciones/comentarios de Jira (ADF) y a páginas de Confluence, con paneles, estados de color, tablas, código y títulos. Úsala al redactar descripciones de tickets, subtareas, comentarios o páginas de Confluence.
---

# Markdown para Jira y Confluence (dev-tool)

dev-tool convierte este Markdown a ADF (Jira) o al formato de almacenamiento de Confluence. `Confluence Read`
devuelve las páginas en esta misma notación, así que se puede leer, editar y volver a publicar sin perder formato.

## Sintaxis

| Escribes | Resultado |
|---|---|
| `# Título` … `###### Título` | Títulos H1 a H6 |
| Líneas seguidas | Un párrafo con saltos de línea |
| Línea en blanco | Párrafo nuevo |
| ```` ```bash ```` … ```` ``` ```` | Bloque de código con lenguaje (bash, powershell, java, sql, json, yaml, xml…) |
| `:::info` … `:::` | Panel azul. También `note`, `warning` (amarillo), `success` (verde), `error` (rojo) |
| `\| A \| B \|` + `\|---\|---\|` | Tabla; la primera fila es encabezado |
| `- item` / `1. item` | Listas |
| `---` | Separador |
| `**negrita**`, `*cursiva*`, `` `código` `` | Formato en línea |
| `[texto](https://...)` | Enlace |
| `{status:EN CURSO\|blue}` | Estado (lozenge). Colores: neutral, purple, blue, red, yellow, green |

Los estados funcionan dentro de tablas. Dentro de un panel se puede usar cualquier otro formato.

## Plantilla

~~~markdown
Objetivo de la tarea en una o dos líneas.
Contexto adicional en la línea siguiente.

```bash
mvn -B clean verify
```

:::info
Prerrequisito o aviso importante con **negrita** y `código`.
:::

| Paso | Responsable | Estado |
|---|---|---|
| Compilar | Backend | {status:OK|green} |
| Probar | QA | {status:PENDIENTE|yellow} |

# Evidencias

- Log de la ejecución
- Captura del resultado
~~~

## Cómo enviarlo

Guarda el texto en un `.md` (UTF-8) y usa:

- Jira: `{{DEVTOOL}} Jira ...` con `-DescriptionFile` (CreateSubtask), `-ValueFile` (UpdateField `-Field description`), `-CommentFile` (Comment).
- Confluence: `{{DEVTOOL}} Confluence ...` con `-InputFile` (Create, Update, Publish).

Para una línea corta sirve `-Description "a\nb"` / `-Content "..."` (`\n` = salto de línea).
