---
agent: atlassian
description: Actualiza la descripción o un campo de un ticket de Jira sin perder el contenido anterior
argument-hint: clave del ticket (KAN-12)
---

Actualiza **${input:issue:Clave del ticket}**: ${input:cambio:Qué quieres cambiar}

1. Lee el ticket (`{{DEVTOOL}} Jira Subtasks -Issue <issue> -Json`) y, si cambias la descripción, guarda la actual antes.
2. Si es un campo distinto de la descripción, busca su id con `{{DEVTOOL}} Jira Fields -Filter <texto> -Json`.
3. Prepara el valor (Markdown para la descripción, con la skill `atlassian-markdown`) y ejecuta
   `{{DEVTOOL}} Jira UpdateField -Issue <issue> -Field <id> -ValueFile <archivo>.md` primero con `-DryRun`.
4. Confírmame el resultado leyendo de nuevo el ticket.