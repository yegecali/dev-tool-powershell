---
agent: dev-tool
description: Cambia el entorno a la configuración de otra empresa (JDK, Maven, settings.xml, variables)
argument-hint: nombre del perfil (dev-tool Profile List)
---

Cambia mi entorno al perfil **${input:perfil:Nombre del perfil (dev-tool Profile List)}**.

1. `{{DEVTOOL}} Profile List -Json` para confirmar que existe.
2. `{{DEVTOOL}} Profile Use -Name <perfil> -DryRun -Json` y muéstrame qué va a cambiar (JDK, Maven,
   settings.xml, variables).
3. Si te confirmo, ejecútalo sin `-DryRun` y recuérdame abrir una terminal nueva.