# Changelog

Todos los cambios importantes de dev-tool se documentan aquí.

El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y el proyecto usa
[versionado semántico](https://semver.org/lang/es/). La versión vive en `lib/registry/Registry.ps1` (`$script:DevToolVersion`)
y el workflow de release verifica que coincida con el tag `vX.Y.Z` y con una sección de este archivo.

## [Unreleased]

### Agregado

- **Diagnóstico de "Acceso denegado" / antivirus-EDR corporativo:** si `%LOCALAPPDATA%\dev-tool\logs` no se puede
  crear o escribir, dev-tool intenta `%TEMP%\dev-tool\logs` como respaldo y, si tampoco funciona, expone el motivo
  en `logInitError` (resultado `-Json`/`-ResultFile`) en vez de perderlo en silencio. `dev-tool.cmd` ahora también
  deja `launch.log` con la hora de cada intento de lanzamiento y su exit code, escrito solo con comandos internos
  de `cmd.exe`, para poder cruzarlo con el Visor de eventos o la consola de seguridad cuando el antivirus/EDR
  (CrowdStrike, Defender, AppLocker…) bloquea el lanzamiento de `powershell`/`pwsh` antes de que dev-tool corra.
- Notificaciones de escritorio al terminar comandos, con la API nativa de Windows y sin dependencias.
  Se desactivan por invocación con `-NoNotify` o con `DEVTOOL_NOTIFY=0`.
- `Jira UpdateField` muestra y devuelve la URL del ticket en cada actualización (`issues: [{key, url}]`).
- Menú de Jira: "Mis subtareas pendientes" y "Mis tickets asignados (elegir tipo)" buscan lo asignado a la
  persona sin pedir el ticket.
- **Cookie de Atlassian desactualizada**: dev-tool lee el vencimiento de `tenant.session.token` (es un JWT) y avisa
  *"la cookie de sesión está vencida"* sin llamar a Jira; también detecta el rechazo de Atlassian (401 o
  redirección al login). Con una persona del otro lado (CLI o menú) ofrece actualizarla en el momento.
- `Jira SetCookie` / `Confluence SetCookie`: actualiza la cookie desde el portapapeles (`-FromClipboard`), con
  `-Cookie` o pidiéndola oculta. La verifica contra Atlassian antes de guardarla y la escribe en la variable de
  usuario o en el archivo de config (también en `confluence.json` si compartían la cookie). Nunca se muestra.
- `Jira Cookie` / `Confluence Cookie`: estado de la cookie sin red (vigente hasta / vencida desde).
- `error.code` en el resultado JSON (`COOKIE_EXPIRED`, `COOKIE_MISSING`, `COOKIE_INVALID`) para agentes.
- `Doctor` muestra la vigencia de la cookie y avisa cuando faltan menos de 24 h.
- Opción "Actualizar cookie de sesión" en los menús de Jira y Confluence.
- Descripciones y comentarios de Jira en **Markdown** (títulos, código, paneles `:::info`, tablas, listas,
  estados `{status:X|color}`, negrita, cursiva, enlaces), convertidos a ADF. Nuevos `-DescriptionFile`,
  `-ValueFile` y `-CommentFile` para textos de varias líneas.
- Confluence usa el **mismo Markdown que Jira**: paneles `:::info` (tip/note/warning), estados `{status:X|color}`,
  código con lenguaje, tablas y saltos de línea. `Confluence Read` devuelve esa misma notación, así que una página se
  puede leer, revisar, editar y volver a publicar sin perder formato. `-PageId`/`-ParentId` aceptan la URL de la
  página, y `Create` con `-ParentId` y sin `-Space` usa el espacio del padre.
- **`dev-tool Copilot Install -Path <proyecto>`**: configura GitHub Copilot (VS Code e IntelliJ) en cualquier proyecto
  para que use dev-tool: instrucciones, agentes `dev-tool` y `atlassian`, 11 prompts y 4 skills, orientados a usar el
  CLI. No copia los scripts: llaman a dev-tool por `dev-tool.cmd` (si está en el PATH) o por su ruta. `Status` y
  `Uninstall` respetan los archivos propios del proyecto y los que modificaste. Guía en `docs/copilot.md`.
- `Env -JavaVersion` / `-MavenVersion` aceptan la carpeta de cualquier instalación (o su `bin`), aunque no esté en
  `settings.json`.
- `Jira Search`: busca tickets por JQL o por `-Type`, `-Project` y `-Status` (`-Max`, paginado).

### Cambiado

- `lib\` se reorganizó en carpetas por área (`core`, `registry`, `java`, `services`, `atlassian`, `utils`,
  `diagnostics`, `menu`) con archivos chicos; `lib\Loader.ps1` los carga en orden.
- `Doctor`, la instalación de certificados y `SetCookie` se partieron en funciones por responsabilidad
  (chequeos por área; keystore / cadena TLS / importación; leer / verificar / guardar la cookie). Sin cambios de
  comportamiento.
- **Kafka se lanza con `java -cp libs\*`** en vez de los `.bat` de `bin\windows` (que fallan con rutas largas,
  dependen de `wmic` y crean `logs\` dentro de la carpeta de Kafka). La clase principal se lee del `.bat`, así que
  sirve para Kafka 3.x y 4.x. Nuevo `logDir` en `kafka.json` (por defecto `%LOCALAPPDATA%\dev-tool\services\kafka-logs`).
- Kafka 4.1+: el consumer usa `--formatter-property` y el producer `--reader-property` (con `--property` Kafka 4.4
  ya no mostraba clave, partición ni timestamp).
- `config\` apunta a los binarios de `C:\binarios` (JDK 21/25, Maven 3.10.1/3.8.6, Kafka 4.4, Redis 8.10, H2 2.5);
  Redis usa `config\redis\redis-dev.conf` (sin persistencia, no escribe en la carpeta del binario).

### Corregido

- Los tests fijaban el modo no interactivo antes de cargar los módulos y se perdía; ahora cualquier `Read-Host`
  durante un test falla de inmediato en vez de colgar la CI.
- `Kafka DeleteTopic` en Windows dejaba el broker caído y sin poder arrancar (KAFKA-1194): ahora limpia las
  carpetas del tópico y lo reinicia (`data.brokerRestarted`).
- `Kafka Produce`: el primer mensaje llegaba con un BOM y las letras no ASCII (ñ, tildes) como `?`.
- `Kafka Consume` devolvía `ok` aunque el consumer no hubiera llegado a correr.
- Redis compilado con Cygwin no arrancaba con `configFile` (no entiende rutas `C:\...`).
- Un servicio que fallaba al arrancar con `-Json` dejaba colgado a dev-tool (las líneas de su log en
  `error.failedOutput` colgaban `ConvertTo-Json`).
- `H2 Query` fallaba con consultas de una sola columna.
- `M2Settings Backups` / `Restore` y el menú fallaban cuando había un solo backup.
- Confluence: publicar un `.md` bajado con `Read -OutFile` metía en la página el comentario de la fuente y el título;
  los bloques de código leídos quedaban con una `n` suelta; un `{status:X|color}` dentro de una tabla se partía en dos
  celdas (también en Jira).
- **Jira y Confluence no enviaban la cookie**: Windows PowerShell 5.1 descarta el header `Cookie` pasado en
  `-Headers`, así que Atlassian respondía 401 (o datos de acceso anónimo). Ahora la cookie va en una `WebSession`.
- Los errores HTTP de Atlassian muestran el motivo que envía el servidor (antes solo "Solicitud incorrecta").

## [1.0.0] - 2026-11-16

Primera versión publicada.

### Agregado

- **Punto de entrada `dev-tool`** (`dev-tool.ps1` + `dev-tool.cmd`), instalable en el PATH del usuario con
  `dev-tool Install`, con menú interactivo y comandos directos.
- **Registro de comandos** (`lib/Registry.ps1`): cada módulo declara sus comandos, acciones y parámetros. dev-tool
  valida los argumentos (tipos, valores permitidos, requeridos, alias, pipeline) y genera `Help`, `-Help` y el
  catálogo `Help -Json`.
- **Java y Maven**: varias versiones en `settings.json`, elección interactiva o con `-JavaVersion`/`-MavenVersion`,
  detección de instalaciones (`Versions`), `JAVA_HOME`/`M2_HOME`/`MAVEN_HOME` y PATH del usuario (`Env`).
- **Certificados** (`Certs`): descarga la cadena TLS de los dominios de `domains.json` y la importa con keytool,
  sin duplicar. Si el `cacerts` no es escribible usa un truststore de usuario vía `JAVA_TOOL_OPTIONS`.
- **Perfiles por empresa** (`Profile Use`): JDK, Maven, `settings.xml`, proxy, variables y certificados de una vez.
- **settings.xml por empresa** (`M2Settings`): cambiar con backup, restaurar y guardar perfiles.
- **Servicios locales**: Redis, Kafka (KRaft y ZooKeeper) y H2, con ventana o en segundo plano (`window`), PID
  registrado, log y acción `Logs`.
- **Kafka**: tópicos, producir (`-Message`, `-MessageFile`) y consumir con datos estructurados.
- **H2**: servidor, consola web, consultas con filas como datos, scripts, inicialización y exportación.
- **Jira**: subtareas (`-SummaryFile`), actualización de campos y comentarios sobre el ticket, sus subtareas o ambos.
- **Confluence**: leer como Markdown, buscar, crear, actualizar, publicar `.md` y comentar.
- **Utilidades**: URL encode/decode, Base64 (URL-safe), hash/HMAC (hex/Base64), JWT (fechas, estado, firma HS*) y
  puertos (`Port Who/List/Kill`).
- **Diagnóstico**: `Doctor` (entorno completo con sugerencias) y `Config Validate` (esquemas JSON).
- **Esquemas JSON** en `config/schemas/` para autocompletado y validación en VS Code.
- **Modo no interactivo** para agentes y CI: nada pregunta; exit codes `0`/`1`/`2`; `-Json` y `-ResultFile` con
  `data`, pasos, error, sugerencia y log.
- **Salida** con íconos, cada comando externo con su resultado, pasos con resumen, bloque de error con sugerencias y
  log diario en `%LOCALAPPDATA%\dev-tool\logs`.
- **Calidad**: tests de Pester (`dev-tool Dev Test`), PSScriptAnalyzer (`dev-tool Dev Lint`) y validador de
  scripts (`tools/validate-scripts.ps1`).
- **GitHub Actions**: validación de scripts (action propia `validate-scripts`), tests en Windows PowerShell 5.1 y
  PowerShell 7, y release automático por tag.
- **Documentación**: `README.md` (personas) y `AGENTS.md` (agentes).

### Seguridad

- No requiere permisos de administrador con la configuración por defecto.
- Contraseñas, `-Key` y JWT se ocultan en pantalla y en el log; `jira.json` y `confluence.json` están en
  `.gitignore` (se versionan solo los `*.example.json`).

[Unreleased]: https://github.com/OWNER/REPO/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/OWNER/REPO/releases/tag/v1.0.0
