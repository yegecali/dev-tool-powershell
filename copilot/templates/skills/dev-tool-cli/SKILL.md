---
name: dev-tool-cli
description: Cómo usar el CLI dev-tool de esta máquina sin interacción (versiones de Java/Maven, perfiles por empresa, settings.xml, certificados, Redis, Kafka, H2, puertos, utilidades, Jira, Confluence), leer su resultado JSON y reaccionar a los errores. Úsala siempre que haya que configurar el entorno de desarrollo o ejecutar dev-tool.
---

# Usar dev-tool

## Invocación

```powershell
{{DEVTOOL}} <Comando> <Acción> [-Parametro valor] -Json
```

- Parámetros `-Nombre valor`; switches sin valor (`-Force`). Listas separadas por coma sin espacios
  (`-Port 8080,9092`, `-Issue KAN-1,KAN-2`).
- Opciones globales: `-Json` (resultado en la última línea), `-DryRun` (no cambia nada), `-ResultFile <ruta>`
  (el mismo JSON en un archivo), `-Quiet`.
- Catálogo exacto con todos los parámetros y valores permitidos: `{{DEVTOOL}} Help -Json`.
- Ayuda de una acción: `{{DEVTOOL}} <Comando> <Acción> -Help`.

## Resultado

```json
{ "ok": true, "exitCode": 0, "data": { }, "error": null, "steps": [ ], "log": "..." }
```

| exitCode | Significado | Qué hacer |
|---|---|---|
| 0 | OK | Usar `data` |
| 1 | Falló (servicio caído, red, cookie, permisos) | Leer `error.message`, `error.hint`, `error.failedOutput` |
| 2 | Invocación incorrecta (parámetro, valor, acción interactiva) | Corregirla; no repetirla igual |

`error.code`: `COOKIE_EXPIRED` / `COOKIE_MISSING` → pedir la cookie y `{{DEVTOOL}} Jira SetCookie -FromClipboard`;
`COOKIE_INVALID` → la cookie nueva no sirve, pedir otra.

## Tareas frecuentes

| Tarea | Comando |
|---|---|
| Diagnóstico del entorno | `Doctor`, `Config Validate`, `Status` |
| Ver versiones de Java y Maven | `Versions` |
| Cambiar Java / Maven | `Env -JavaVersion 21 -MavenVersion 3.9.9` (nombre de `Versions`, número de versión o carpeta de otra instalación) |
| Configuración completa de una empresa | `Profile List`, `Profile Use -Name <perfil>` |
| settings.xml de Maven | `M2Settings List`, `M2Settings Use -Profile <perfil>`, `M2Settings Restore -Backup last` |
| Certificados en el JDK | `Certs` |
| Kafka local | `Kafka Start`, `Kafka CreateTopic -Topic t -Partitions 3`, `Kafka Produce -Topic t -MessageFile mensajes.txt`, `Kafka Consume -Topic t -FromBeginning -MaxMessages 10`, `Kafka Logs -Lines 50`, `Kafka Stop` |
| H2 local | `H2 Start`, `H2 Tables -Database demo`, `H2 Query -Database demo -Sql "SELECT ..."`, `H2 Stop` |
| Redis local | `Redis Start`, `Redis Status`, `Redis Stop` |
| Quién usa un puerto | `Port Who -Port 8080`; liberarlo: `Port Kill -Port 8080 -Force` |
| Decodificar un JWT | `Util Jwt -Text "<token>"` |
| Hash, Base64, URL | `Util Hash -Text x -Algorithm SHA256`, `Util B64Encode -Text x`, `Util UrlEncode -Text "a b"` |
| Jira y Confluence | Ver el agente `atlassian` y la skill `atlassian-markdown` |

Detalle completo (todas las operaciones, formas de indicar versiones o carpetas, qué devuelve cada una):

- **Java, Maven, settings.xml, perfiles y certificados** → skill `dev-tool-java-maven`.
- **Redis, H2 y Kafka** (levantar, estado, logs, tablas y SQL, tópicos y mensajes) → skill `dev-tool-servicios`.

## Reglas

- Acciones que cambian estado: primero `-DryRun`.
- Sin acciones interactivas (`Redis Cli`, `H2 Shell`, `Kafka Produce` sin `-Message`/`-MessageFile`,
  `Kafka Consume` sin `-MaxMessages`).
- Los servicios corren en segundo plano; si `Start` falla, el final de su log viene en `error.failedOutput`.
- La configuración de dev-tool (rutas de los binarios, perfiles, cookie) es de la máquina: no la edites.
