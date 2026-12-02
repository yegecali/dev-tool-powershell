# AGENTS.md: cómo invocar dev-tool sin interacción

Referencia para agentes, CI y scripts. Cómo funciona por dentro y cómo se configura: [README.md](README.md).

## 1. Reglas

1. **Invoca siempre `Comando Acción` completos.** Sin ellos, en modo no interactivo termina con exit 2 y la lista de
   acciones válidas.
2. **Usa `-Json`** (o `-ResultFile <ruta>`). Decide por `exitCode`/`ok` y lee los resultados en `data`, no en el texto.
3. **Antes de cambiar estado, prueba con `-DryRun`** (acciones con efecto `write`).
4. **No uses acciones `interactive`** (`Redis Cli`, `H2 Shell`). Fallan con exit 2 e indican la alternativa.
   `Kafka Produce` sin `-Message`/`-MessageFile` y `Kafka Consume` sin `-MaxMessages` abren el producer/consumer de
   Kafka en una ventana nueva (persona interactúa ahí); no esperan resultado ni devuelven `data`.
5. **`Port Kill` necesita `-Force`.** Comprueba antes con `Port Who` qué proceso vas a matar.
6. **No repitas credenciales en tus mensajes.** dev-tool oculta `-Key` y los JWT en su salida y en el log.
7. **Si el error es de configuración** (ruta inexistente, JSON inválido), repórtalo a la persona con `error.hint`;
   no edites `config\jira.json` ni `config\confluence.json`.
8. **Cookie de Atlassian desactualizada** (`error.code` = `COOKIE_EXPIRED` o `COOKIE_MISSING`): no reintentes. Pide
   a la persona la cookie nueva y ejecútalo tú con `dev-tool Jira SetCookie -FromClipboard` (si la copió) o con
   `-Cookie "<valor>"`. Antes de una tarea larga en Jira o Confluence, `dev-tool Jira Cookie -Json` dice sin red si
   está vigente (`data.status`).
9. **Descubre comandos con `dev-tool Help -Json`**: el catálogo (comandos, acciones, parámetros, tipos, valores
   permitidos, efecto) sale del mismo registro con el que dev-tool valida los argumentos.

## 2. Cómo invocarlo

Ruta: `C:\Projects\scripts-ps1`.

| Desde | Comando |
|---|---|
| cmd, bash, PowerShell, CI, otro proceso (recomendado) | `python C:\Projects\scripts-ps1\dev-tool.py <Comando> <Acción> [parámetros]` |
| con dev-tool instalado (`pip install -e .`) y en el PATH | `dev-tool <Comando> <Acción> [parámetros]` |

No hay `.cmd` ni `.ps1` involucrados: `dev-tool.py` es Python puro (3.8+), sin dependencias de terceros. A
propósito: `python dev-tool.py ...` no dispara el patrón de línea de comando (`powershell -ExecutionPolicy
Bypass -File ...`) que algunos EDR corporativos (CrowdStrike incluido) vigilan como posible indicador de
ataque — ver [MIGRATION_PYTHON.md](MIGRATION_PYTHON.md).

- Parámetros: `-Nombre valor` o `-Nombre:valor`. Los switches no llevan valor (`-Force`), o `-Force:false`.
- Los valores con espacios van entre **comillas dobles** y las comillas internas como `\"`:
  `-Message "{\"id\":1}"`.
- Listas: **separadas por coma, sin espacios** (`-Port 8080,9092`, `-Issue PROJ-1,PROJ-2`).
- Texto libre que puede tener comas (`-Message`, `-Summary`): un valor por invocación, o un archivo con
  **un valor por línea**: `-MessageFile <archivo>`, `-SummaryFile <archivo>`.
- Un parámetro desconocido, un tipo inválido o un valor fuera de la lista permitida es un **error de uso (exit 2)
  con JSON**. Se valida contra el registro de comandos (`devtool/core/registry.py`), no por argparse/sys.argv suelto.

## 3. Opciones globales

Se pueden poner en cualquier posición.

| Opción | Efecto |
|---|---|
| `-Json` | Implica `-NonInteractive` y `-NoEmoji`; imprime el resultado como **última línea** de stdout |
| `-ResultFile <ruta>` | Guarda el mismo JSON en un archivo (UTF-8). Lo más robusto: no depende de parsear stdout |
| `-NonInteractive` | Nunca pregunta. Automático si stdin está redirigido o `DEVTOOL_NONINTERACTIVE=1` |
| `-DryRun` | No modifica nada; muestra lo que haría |
| `-Quiet` | No muestra cada comando externo (igual quedan en el log) |
| `-NoEmoji` | Salida ASCII |
| `-Help` | Ayuda del comando/acción indicados (no valida requeridos) |
| `-ConfigPath`, `-DomainsPath`, `-ProfilesConfigPath`, `-RedisConfigPath`, `-KafkaConfigPath`, `-H2ConfigPath`, `-JarsConfigPath`, `-JiraConfigPath`, `-ConfluenceConfigPath` | Otros archivos de configuración (por defecto `config\*.json`) |

Variables de entorno: `DEVTOOL_NONINTERACTIVE=1|0`, `DEVTOOL_EMOJI=1|0`, `JIRA_SESSION_TOKEN` (cookie de
Atlassian, la define la persona).

## 4. Resultado y exit codes

| Exit | Significado | Qué hacer |
|---|---|---|
| `0` | OK | Continuar; los resultados están en `data` |
| `1` | Falló la ejecución (servicio caído, red, cookie vencida, permisos…) | Leer `error.message`, `error.hint` y `error.failedOutput` |
| `2` | Error de uso: falta un parámetro, acción o valor inválido, archivo de entrada inexistente o acción que requiere una persona | Corregir la invocación; no reintentar igual |

```json
{
  "ok": true,
  "exitCode": 0,
  "command": "dev-tool Port Who -Port 8080 -Json",
  "nonInteractive": true,
  "dryRun": false,
  "durationMs": 812,
  "steps": [ { "name": "Port Who", "status": "ok", "durationMs": 420 } ],
  "data": [ { "port": 8080, "free": false, "processes": [ { "pid": 1234, "name": "java", "app": "Spring Boot", "...": "..." } ] } ],
  "error": null,
  "log": "C:\\Users\\<usuario>\\AppData\\Local\\dev-tool\\logs\\2026-11-16.log"
}
```

- `steps[].status`: `ok`, `error` o `skipped` (no corrió porque falló uno anterior).
- `data`: resultado de la acción. Con varios pasos (`All`, `Status`, `Profile Use`) es un objeto `{ "<paso>": data }`.
  `Doctor`, `Config Validate`, `Dev Test` y `Dev Lint` llenan `data` **también cuando fallan** (el detalle de qué falló).
- `error` (si `ok` es `false`): `kind` (`usage`/`error`), `code`, `message`, `step`, `hint`, `failedCommand`,
  `failedExit` y `failedOutput` (últimas líneas del comando externo o del log del servicio que falló).
- `error.code` es estable, para reaccionar sin depender del texto del mensaje:

| `error.code` | Significado | Qué hacer |
|---|---|---|
| `COOKIE_EXPIRED` | La cookie de Atlassian venció o Atlassian la rechazó (401 o login) | Pedir una nueva y `Jira SetCookie` |
| `COOKIE_MISSING` | No hay cookie configurada | Ídem |
| `COOKIE_INVALID` | `SetCookie` probó la cookie nueva y Atlassian la rechazó (no se guardó) | Pedir otra; verificar que sea `tenant.session.token` del sitio correcto |
| `null` | Error sin código específico | Leer `message` y `hint` |

## 5. Servicios en segundo plano (Kafka, H2, Redis)

En modo no interactivo (`"window": "auto"`, el default) los servicios se levantan **sin ventana**:

- La salida va a `%LOCALAPPDATA%\dev-tool\services\<servicio>.log` y el PID a `<servicio>.json`.
- `Start` espera a que el puerto responda. Si el proceso termina antes o no responde a tiempo, el error trae el final
  del log en `error.failedOutput`.
- `Stop` mata exactamente el árbol de procesos registrado; `Status` informa el PID, el modo y la ruta del log.
- `Kafka Logs`, `H2 Logs` y `Redis Logs` (`-Lines n`) devuelven las últimas líneas en `data`.
- Si tu entorno de ejecución mata los procesos hijos al terminar, los servicios mueren con él: levántalos desde un
  proceso que siga vivo.

## 6. Catálogo de comandos

Efecto: **read** (no cambia nada) · **write** (cambia estado; probar con `-DryRun`) · **window** (levanta un
proceso aparte y vuelve) · **interactive** (requiere persona: no usar).

### Java y Maven

| Invocación | Efecto | Qué hace / `data` |
|---|---|---|
| `Versions` | read | Versiones configuradas e instaladas no configuradas → `{java:{configured,discovered}, maven:{...}}` |
| `Env [-JavaVersion <v>] [-MavenVersion <v>] [-UseDefault]` | write | `JAVA_HOME`, `M2_HOME`, `MAVEN_HOME`, PATH. Sin versión en modo no interactivo usa la `default` |
| `Certs [-JavaVersion <v>\|all] [-Force]` | write | Importa al cacerts los certificados de `domains.json` → por JDK: `certificates[{target,alias,status}]` |
| `All [-JavaVersion <v>] [-MavenVersion <v>] [-Force]` | write | Pasos: elegir versiones → Env → Certs |
| `Status` | read | Variables, herramientas en el PATH y certificados |
| `M2Settings List` | read | settings.xml actual, perfil activo, perfiles |
| `M2Settings Use -Profile <nombre>` | write | Backup + reemplazo (alias `-Name`). Idempotente |
| `M2Settings Backup` / `Backups` | write / read | Backup manual / lista (1 = más reciente) |
| `M2Settings Restore [-Backup last\|<n>\|<nombre>\|<ruta>]` | write | Restaura (respalda el actual antes) |
| `M2Settings Save -Profile <nombre> [-Force]` | write | Guarda el settings.xml actual como perfil |
| `Profile List` / `Profile Current` | read | Perfiles de `profiles.json` / perfil activo |
| `Profile Use -Name <perfil> [-InstallCerts]` | write | Pasos: Perfil → Java y Maven → settings.xml → proxy y variables → certificados → registrar |

`<v>` acepta el `name` de settings.json, una versión (`17`, `17.0.9`; `8` encuentra `1.8.0_x`) o la ruta.

### Servicios

| Invocación | Efecto | Qué hace / `data` |
|---|---|---|
| `Redis Start` / `Stop` / `Status` / `Logs [-Lines n]` | window / write / read / read | Estado: `{running, ping, service{pid,mode,log}}` |
| `Redis Cli` | interactive | No usar: usar `Status` |
| `Kafka Start` / `Stop` / `Status` / `Logs [-Lines n]` | window / write / read / read | `Start` formatea el storage KRaft la primera vez |
| `Kafka ListTopics` | read | `data` = nombres de tópicos |
| `Kafka DescribeTopic -Topic <t>` | read | `data` = líneas de la descripción |
| `Kafka CreateTopic -Topic <t> [-Partitions n] [-ReplicationFactor n]` | write | Idempotente |
| `Kafka CreateTopics` | write | Crea los `topics` de kafka.json |
| `Kafka DeleteTopic -Topic <t>` | write | **Borra el tópico sin confirmación** → `{deleted, brokerRestarted}`. En Windows Kafka se cae al borrar (KAFKA-1194): dev-tool limpia las carpetas del tópico y lo reinicia (tarda ~20 s); `brokerRestarted` = `true` |
| `Kafka Produce -Topic <t> (-Message "x" \| -MessageFile <archivo>) [-WithKey]` | write | `-WithKey`: cada mensaje es `clave:valor` → `{topic, sent}`. Sin `-Message`/`-MessageFile`: abre el producer interactivo en una ventana nueva → `data` = `null` |
| `Kafka Consume -Topic <t> [-MaxMessages n] [-FromBeginning] [-Group g]` | read | Con `-MaxMessages`: timeout 10 s → `data` = `[{timestamp, partition, key, value}]`. Sin `-MaxMessages`: abre el consumer continuo en una ventana nueva → `data` = `null` |
| `H2 Download` | write | Baja el jar de Maven Central a `~\.m2` |
| `H2 Start` / `Stop` / `Status` / `Logs [-Lines n]` | window / write / read / read | `Status`: bases, URL JDBC, tamaño |
| `H2 Tables` / `Describe -Table T` / `Select -Table T [-Limit n]` | read | `data` = filas (objetos columna → valor) |
| `H2 Query -Sql "..."` | write | Una sentencia → filas o `{updateCount}`. Con `-DryRun` no ejecuta lo que no sea SELECT |
| `H2 RunScript -ScriptFile <archivo.sql>` / `Init` / `Export [-ScriptFile <salida>]` | write / write / read | Todas aceptan `-Database <db>` (default de h2.json) |
| `H2 Console` | window | Abre el navegador |
| `H2 Shell` | interactive | No usar: usar `Query`/`RunScript` |

### Apps .jar propias (jars.json)

Cada app se configura en `jars.json` (`name`, `jar`, `javaVersion`/`javaHome`, `args`, `jarArgs`, `env`, `port`,
`url`, `window`, `startupTimeoutSeconds`). Se arranca como `java [args] -jar <jar> [jarArgs]`. Sirve para clientes o
herramientas propias que corren como jar (p. ej. un cliente de Kafka como AKHQ).

| Invocación | Efecto | Qué hace / `data` |
|---|---|---|
| `Jar List` | read | Apps configuradas → `[{name, jar, port, url}]` |
| `Jar Start [-Name <app>]` | window | Levanta la app (ventana nueva, o sin ventana según `window`/modo no interactivo); espera el `port` si esta configurado. Sin `-Name`: solo si hay una sola app → `{name, jar, running, port, url, service}` |
| `Jar Status [-Name <app>]` | read | Estado de una app, o de todas si no se indica `-Name` |
| `Jar Logs [-Name <app>] [-Lines n]` | read | Últimas líneas del log (solo si corrió sin ventana) |
| `Jar Stop [-Name <app>]` | write | Detiene exactamente el proceso que levantó dev-tool |

`-Name` se puede omitir si `jars.json` solo tiene una app configurada.

### Atlassian (requiere `JIRA_SESSION_TOKEN`)

| Invocación | Efecto | Qué hace / `data` |
|---|---|---|
| `Jira Me` | read | `{displayName, email, accountId, cookieExpiresAt}` |
| `Jira Cookie` | read | Sin red → `{status (ok\|expiring\|expired\|missing\|unknown), detail, expiresAt}` |
| `Jira SetCookie (-FromClipboard \| -Cookie "<valor>") [-NoVerify]` | write | Verifica y guarda la cookie → `{storedIn, verified, user, expiresAt}`. Acepta el valor, `nombre=valor`, el header Cookie o una línea de curl. `Confluence SetCookie`/`Cookie` son equivalentes (misma cookie) |
| `Jira Search (-Jql "<jql>" \| [-Type Task] [-Project KAN] [-Status "<estado>"]) [-Max 50]` | read | `[{key, type, status, summary, assignee, parent, subtasks, updated, url}]`. Sin ningún filtro: exit 2 (Jira rechaza JQL sin restricciones) |
| `Jira Subtasks -Issue K1[,K2]` | read | `[{key, summary, status, subtasks[{key,type,status,priority,summary}]}]` |
| `Jira Fields [-Filter texto]` | read | `[{id, name, type, items}]` |
| `Jira CreateSubtask -Issue K (-Summary "x" \| -SummaryFile <archivo>) [-Description "a\nb" \| -DescriptionFile <archivo.md>] [-Assignee me\|email\|accountId]` | write | `[{key, summary, url}]` |
| `Jira UpdateField -Issue K[,K2] -Field <id o nombre> (-Value v \| -ValueFile <archivo.md> \| -ValueJson '<json>') [-Target Issue\|Subtasks\|All]` | write | `{field, fieldName, issues: [{key, url}]}`. `-ValueJson null` vacía el campo. El estado no se cambia aquí (transiciones) |
| `Jira Comment -Issue K[,K2] (-Comment "texto" \| -CommentFile <archivo.md>) [-Target Issue\|Subtasks\|All]` | write | `[{issue, commentId, url}]` |
| `Confluence Me` / `Spaces` / `Pages [-Space S]` / `Children -PageId id` | read | Listas `[{id, title, ...}]` |
| `Confluence Search -Search "texto o CQL" [-Space S]` | read | CQL si contiene `=` o `~` |
| `Confluence Read (-PageId id \| -Title "T" [-Space S]) [-OutFile ruta\|auto] [-Raw]` | read | `{id, title, version, url, content}` (Markdown) |
| `Confluence Create -Title "T" [-Space S] [-ParentId id] (-InputFile f \| -Content "md")` | write | `{operation, id, title, version, url}` |
| `Confluence Update (-PageId \| -Title) (-InputFile \| -Content) [-Append]` | write | Reemplaza (o agrega al final) |
| `Confluence Publish [-InputFile f] [-Title "T"] [-Space S] [-ParentId id] [-Append]` | write | Crea o reemplaza por título; sin `-InputFile`/`-Content` publica los `documents` de confluence.json |
| `Confluence Comment (-PageId \| -Title) -Content "texto"` | write | `{pageId, commentId}` |

**Markdown en Jira y Confluence** (descripciones, comentarios y páginas; se convierte a ADF o al formato de Confluence): `# Título`, bloques de código con
lenguaje, paneles `:::info` … `:::` (`info`, `note`, `warning`, `success`, `error`), tablas `| A | B |` (con
`|---|` la primera fila es encabezado), listas `-` y `1.`, `---`, `**negrita**`, `*cursiva*`, código en línea,
`[texto](url)` y estados `{status:TEXTO|color}` (`neutral`, `purple`, `blue`, `red`, `yellow`, `green`). Para
textos de varias líneas usa `-DescriptionFile`, `-ValueFile` o `-CommentFile` (UTF-8) en Jira e `-InputFile` en Confluence.
`Confluence Read` devuelve la página en esta misma notación, así que el flujo para revisar una página es:
`Read -PageId <url> -OutFile pagina.md` → editar `pagina.md` → `Update -PageId <url> -InputFile pagina.md`
(el comentario `<!-- Fuente -->` y el `# Título` que agrega `-OutFile` no se publican). Para páginas hijas:
`Create -Title "X" -ParentId <url del padre> -InputFile x.md` (sin `-Space` usa el espacio del padre).
`-PageId` y `-ParentId` aceptan el id o la URL de la página.

### Utilidades

Todas aceptan `-Text "x"` (o pipeline) o `-InputFile <archivo>`, `-OutFile <archivo>` y `-Copy`. `data` = resultado.

| Invocación | Efecto | `data` |
|---|---|---|
| `Util UrlEncode -Text "a b" [-Form]` | read | `a%20b` (RFC 3986) o `a+b` |
| `Util UrlDecode -Text "a%20b"` | read | `a b` |
| `Util B64Encode -Text "x" [-UrlSafe] [-Encoding UTF8\|ASCII\|Unicode\|Latin1]` | read | Base64 |
| `Util B64Decode -Text "<b64>" [-OutFile f]` | read | Texto (con `-OutFile` guarda los bytes) |
| `Util Hash -Text "x" [-Algorithm MD5\|SHA1\|SHA256\|SHA384\|SHA512\|All] [-Format Hex\|HEX\|Base64] [-Key secreto]` | read | Hash (o HMAC con `-Key`); `All` = una línea por algoritmo |
| `Util Jwt -Text "<token o Bearer token>" [-Key secreto]` | read | `{algorithm, status (valid\|expired\|not-yet-valid\|no-exp), signature, expiresInSeconds, times, header, payload}`. Firma inválida con `-Key` → exit 1. Vencido no es error |
| `Git File -FilePath <ruta> -OutFile <destino> [-Repo <ruta local\|owner/repo\|URL>] [-Ref <rama\|tag\|commit>]` | write | Un archivo de un repo local (default: directorio actual) o de GitHub sin clonar (via `gh api`) → `{source, ref, path, outFile, bytes}` |
| `Git Commit -Commit <sha\|rama\|tag> [-Repo <ruta>] [-Stat] [-File <ruta>]` | read | Metadatos y diff de un commit de un repo local → `{commit, author, date, subject, body, filesChanged, diff}` |
| `Git ChangesSince [-Since <commit\|rama\|tag>] [-Base <rama>] [-Repo <ruta>] [-Stat]` | read | Commits y diff desde `-Since` (o el ultimo merge/PR en `-Base`, default `main`/`master`) hasta `HEAD` → `{repo, since, sinceCommit, until, commits, filesChanged, diff}` |
| `Port Who -Port 8080[,9092]` | read | `[{port, free, processes[{pid, name, app, path, startTime, command, protected}]}]` |
| `Port List [-Filter java]` | read | `[{port, pid, name, app, address}]` |
| `Port Kill -Port 8080 -Force` | write | `[{port, pid, name, app}]`. Procesos del sistema: exit 1 |

### Diagnóstico y dev-tool

| Invocación | Efecto | `data` |
|---|---|---|
| `Doctor [-Online]` | read | `{summary{ok,warn,error,info}, checks[{area,name,status,detail,fix}]}`. Exit 1 solo si hay `error` |
| `Config Validate [-Name settings\|domains\|profiles\|redis\|kafka\|h2\|jars\|jira\|confluence]` | read | `[{name, file, status (ok\|warning\|error\|missing), issues[{path,level,message}]}]` |
| `Config Paths` | read | Rutas de configuración en uso |
| `Help [Comando [Acción]]` | read | Con `-Json`: catálogo completo |
| `Logs [-Lines n]` | read | Últimas líneas del log de hoy |
| `Install` / `Uninstall` | write | PATH del usuario |
| `Copilot Install [-Path <proyecto>] [-Only instructions,agents,prompts,skills] [-Force]` | write | Copia a `<proyecto>\.github` instrucciones, agentes, prompts y skills de Copilot para usar dev-tool (no copia scripts). No pisa archivos existentes ni modificados sin `-Force` → `{project, devtool, files[{kind,file,status}]}` |
| `Copilot Status [-Path <proyecto>]` / `Copilot Uninstall [-Path <proyecto>] [-Force]` | read / write | Estado por archivo / quita lo que instaló (conserva lo modificado salvo `-Force`) |
| `Dev Test [-Filter texto] [-OutFile junit.xml] [-Detailed]` | read | `{total, passed, failed, failures[]}` (pytest sobre `tests_py/`) |
| `Dev Lint [-Path ruta]` | read | `{files, errors, warnings, issues[]}` (pyflakes si esta instalado; si no, solo sintaxis con `ast.parse`) |

## 7. Flujos típicos

```bat
:: Diagnóstico inicial
python dev-tool.py Doctor -Json
python dev-tool.py Config Validate -Json

:: Cambiar a la configuración de otra empresa (probar primero)
python dev-tool.py Profile Use -Name empresa-b -DryRun -Json
python dev-tool.py Profile Use -Name empresa-b -Json

:: Preparar el entorno con versiones explícitas
python dev-tool.py All -JavaVersion 21 -MavenVersion 3.9.9 -ResultFile "%TEMP%\dt.json"

:: Liberar el puerto de una app
python dev-tool.py Port Who -Port 8080 -Json
python dev-tool.py Port Kill -Port 8080 -Force -Json

:: Kafka sin ventanas
python dev-tool.py Kafka Start -Json
python dev-tool.py Kafka CreateTopic -Topic pedidos -Partitions 3 -Json
python dev-tool.py Kafka Produce -Topic pedidos -MessageFile C:\datos\mensajes.txt -Json
python dev-tool.py Kafka Consume -Topic pedidos -FromBeginning -MaxMessages 10 -Json
python dev-tool.py Kafka Logs -Lines 50 -Json

:: Cliente de Kafka propio (jar), configurado en jars.json
python dev-tool.py Jar Start -Name akhq -Json
python dev-tool.py Jar Status -Name akhq -Json
python dev-tool.py Jar Stop -Name akhq -Json

:: H2
python dev-tool.py H2 Start -Json
python dev-tool.py H2 Init -Database demo -Json
python dev-tool.py H2 Query -Database demo -Sql "SELECT * FROM cliente" -Json

:: Jira: varias subtareas desde archivo y comentario en ticket + subtareas
python dev-tool.py Jira CreateSubtask -Issue PROJ-123 -SummaryFile C:\datos\subtareas.txt -Assignee me -Json
python dev-tool.py Jira Comment -Issue PROJ-123 -Comment "Desplegado en QA" -Target All -Json

:: Confluence
python dev-tool.py Confluence Read -PageId 123456 -Json
python dev-tool.py Confluence Publish -InputFile C:\repo\docs\arquitectura.md -Title "Arquitectura" -Space DEV -Json

:: Git: bajar un archivo, ver un commit, ver que cambio desde el ultimo PR
python dev-tool.py Git File -FilePath "src/app.config.json" -OutFile C:\datos\app.config.json -Repo C:\repos\otro-proyecto -Json
python dev-tool.py Git File -FilePath "README.md" -OutFile C:\datos\README.md -Repo owner/repo -Ref v1.2.0 -Json
python dev-tool.py Git Commit -Commit a1b2c3d -Json
python dev-tool.py Git ChangesSince -Stat -Json

:: Utilidades
python dev-tool.py Util Jwt -Text "%TOKEN%" -Json
python dev-tool.py Util Hash -InputFile C:\repo\target\app.jar -Algorithm SHA256 -Json
```

## 8. Errores frecuentes

| `error.message` contiene | Causa | Acción |
|---|---|---|
| `Parametro desconocido` / `Valor invalido` / `Falta -X` | Invocación incorrecta (exit 2) | Corregir; ver `dev-tool <Cmd> <Acción> -Help` o `Help -Json` |
| `necesita a una persona` / `necesita una accion` | Acción interactiva o falta la acción | Usar la alternativa indicada |
| `requiere -Force` | `Port Kill` sin `-Force` | Verificar con `Port Who` y repetir con `-Force` |
| `cookie de sesion esta vencida` (`error.code` `COOKIE_EXPIRED`) | Cookie de Atlassian desactualizada | Pedir la cookie nueva y `dev-tool Jira SetCookie -FromClipboard` |
| `no responde` / `no esta corriendo` | Servicio apagado | Ejecutar `<Servicio> Start` y reintentar |
| `termino al arrancar` / `no respondio` | El servicio falló al levantar | Leer `error.failedOutput` (final del log) y reportar |
| `No se encontro ... en` / `NO EXISTE` / `JSON invalido` | Configuración | Reportar a la persona; `Doctor` y `Config Validate` ayudan |
| `es un proceso del sistema` | `Port Kill` sobre un proceso protegido | No reintentar |

El campo `log` del JSON apunta al archivo con cada comando ejecutado, su salida y la traza de errores.
