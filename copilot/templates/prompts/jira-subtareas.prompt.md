---
agent: atlassian
description: Crea subtareas en un ticket de Jira con descripción en Markdown
argument-hint: clave del ticket padre (KAN-12)
---

Crea subtareas en **${input:issue:Clave del ticket padre}**:

1. `{{DEVTOOL}} Jira Subtasks -Issue <issue> -Json` para ver el ticket y las subtareas que ya tiene.
2. Propón las subtareas que faltan (resumen + descripción) y espera mi confirmación.
3. Escribe cada descripción en un `.md` con el formato de la skill `atlassian-markdown` (paneles, tablas, estados,
   código).
4. Crea cada una con `{{DEVTOOL}} Jira CreateSubtask -Issue <issue> -Summary "..." -DescriptionFile <archivo>.md -Assignee me`,
   primero con `-DryRun`.
5. Lista las claves creadas con su URL.