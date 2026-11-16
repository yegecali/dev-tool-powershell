---
agent: atlassian
description: Revisa una página de Confluence y la actualiza o crea páginas hijas
argument-hint: URL de la página
---

Revisa la página **${input:pagina:URL o id de la página de Confluence}**.

1. `{{DEVTOOL}} Confluence Read -PageId "<pagina>" -OutFile pagina.md -Json` y lee `pagina.md`.
2. Revísala: información desactualizada, errores, pasos que faltan, formato. Dame una lista corta de hallazgos.
3. Propón los cambios en el Markdown (formato de la skill `atlassian-markdown`) y espera mi confirmación.
4. Publica con `{{DEVTOOL}} Confluence Update -PageId "<pagina>" -InputFile pagina.md` (primero `-DryRun`).
5. Si hace falta documentación nueva debajo de esa página, créala con
   `{{DEVTOOL}} Confluence Create -Title "..." -ParentId "<pagina>" -InputFile nueva.md` y muéstrame las URLs.