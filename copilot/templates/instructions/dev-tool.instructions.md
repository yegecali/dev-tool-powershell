---
applyTo: "**"
description: Cómo usar el CLI dev-tool de esta máquina para el entorno de desarrollo, Jira y Confluence
---

# dev-tool en esta máquina

En esta máquina está instalado **dev-tool**, un CLI para el entorno de desarrollo: versiones de Java y Maven,
`settings.xml` y perfiles por empresa, certificados, Redis, Kafka, H2 y apps `.jar` propias (`Jar`, configuradas en
jars.json: p. ej. un cliente de Kafka como AKHQ) locales, puertos ocupados, utilidades (Base64, URL, hash, JWT),
repositorios git (`Git File`, `Git Commit`, `Git ChangesSince`) y Jira / Confluence.

Cuando una tarea tenga que ver con eso, **usa dev-tool en la terminal** en vez de hacerlo a mano:

```powershell
{{DEVTOOL}} <Comando> <Acción> [-Parametro valor] -Json
```

- Siempre `-Json`. Decide por `ok` / `exitCode` (0 OK, 1 falló, 2 invocación incorrecta); los datos están en `data`
  y el error en `error.message`, `error.hint` y `error.code`.
- Antes de cualquier acción que cambie algo, ejecútala primero con `-DryRun` y explica qué va a pasar.
- No adivines comandos: `{{DEVTOOL}} Help -Json` da el catálogo completo (acciones, parámetros, valores, efecto).
- No uses acciones interactivas (`Redis Cli`, `H2 Shell`).
- `Kafka Produce` sin `-Message`/`-MessageFile` y `Kafka Consume` sin `-MaxMessages` abren el producer/consumer de
  Kafka en una ventana nueva para que la persona interactúe ahí; no esperan resultado ni devuelven `data`.
- dev-tool tiene su propia configuración (rutas de JDK, Maven, Kafka, cookie de Atlassian). **No la busques ni la
  edites**: si algo falta, el error lo dice en `error.hint`; repórtalo a la persona.
- Cookie de Jira/Confluence vencida (`error.code` `COOKIE_EXPIRED` o `COOKIE_MISSING`): no reintentes. Pide a la
  persona que copie `tenant.session.token` del navegador y ejecuta `{{DEVTOOL}} Jira SetCookie -FromClipboard`.
- No muestres cookies, tokens ni contraseñas en tus respuestas.
- Si te preguntan qué cambió **desde el último PR** (o "desde qué PR"), pregunta primero a cuál se refieren
  (lista los PR candidatos con `gh pr list` si hay `gh`) antes de ejecutar `Git ChangesSince`. Si en cambio dan un
  commit, rama o tag concreto, ejecuta `Git ChangesSince -Since <eso>` directo, sin preguntar. Para ver el detalle
  de un archivo de un repositorio (para documentarlo o analizarlo), bájalo primero con `Git File` y analiza el
  archivo guardado.
- Si te piden **levantar/abrir/arrancar un cliente de Kafka** (p. ej. AKHQ) o cualquier app que corra como `.jar`,
  no escribas un script nuevo: usa `{{DEVTOOL}} Jar Start -Name <app> -Json` (la app ya debe estar declarada en
  `jars.json`; si no existe, dile a la persona que la agregue ahí, no inventes la ruta del jar). Dile dónde quedó
  arriba con la `url` del resultado. Para verla sin levantarla o para detenerla: `Jar Status` / `Jar Stop`.

Para operar el entorno usa el agente `dev-tool`; para Jira y Confluence, el agente `atlassian`. Las skills
`dev-tool-cli`, `dev-tool-java-maven`, `dev-tool-servicios` y `atlassian-markdown` tienen el detalle.
