# Changelog

Todos los cambios importantes de dev-tool se documentan aquí.

El formato sigue [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y el proyecto usa
[versionado semántico](https://semver.org/lang/es/). La versión vive en `lib/registry/Registry.ps1` (`$script:DevToolVersion`)
y el workflow de release verifica que coincida con el tag `vX.Y.Z` y con una sección de este archivo.

## [Unreleased]

### Agregado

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

### Cambiado

- `lib\` se reorganizó en carpetas por área (`core`, `registry`, `java`, `services`, `atlassian`, `utils`,
  `diagnostics`, `menu`) con archivos chicos; `lib\Loader.ps1` los carga en orden.
- `Doctor`, la instalación de certificados y `SetCookie` se partieron en funciones por responsabilidad
  (chequeos por área; keystore / cadena TLS / importación; leer / verificar / guardar la cookie). Sin cambios de
  comportamiento.

### Corregido

- Los tests fijaban el modo no interactivo antes de cargar los módulos y se perdía; ahora cualquier `Read-Host`
  durante un test falla de inmediato en vez de colgar la CI.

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
