---
agent: dev-tool
description: Diagnostica el entorno de desarrollo (Java, Maven, config, servicios, cookie de Jira)
---

Diagnostica mi entorno con dev-tool:

1. `{{DEVTOOL}} Doctor -Json` y `{{DEVTOOL}} Config Validate -Json`.
2. Agrupa los chequeos con `status` `error` y `warn` por área y explica cada uno en una línea.
3. Para cada problema, indica el comando exacto que lo corrige (campo `fix`). No ejecutes correcciones que cambien
   variables de entorno o archivos sin preguntarme.