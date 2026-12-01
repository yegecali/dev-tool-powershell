# dev-tool

> **Esta rama (`migrate-python`) esta migrando el CLI de PowerShell a Python puro — ver
> [MIGRATION_PYTHON.md](MIGRATION_PYTHON.md) para que esta portado, que falta y por que.** Mientras dura la
> migracion, este README (y AGENTS.md) todavia describen la version PowerShell, que sigue intacta en
> `dev-tool.ps1`/`lib/*.ps1` para los comandos que aun no tienen equivalente en `devtool/`.

Herramienta de línea de comandos para preparar y operar un entorno de desarrollo Java en Windows desde un
solo lugar:

- **Java y Maven:** varias versiones instaladas, elegir cuál usar (`JAVA_HOME`, `M2_HOME`, `PATH`).
- **Perfiles por empresa:** un comando cambia JDK, Maven, `settings.xml`, proxy, variables y certificados.
- **Certificados:** instalar en el `cacerts` los certificados de los dominios internos (Nexus, Artifactory…).
- **Servicios locales:** Redis, Kafka y H2, con ventana o en segundo plano con log.
- **Atlassian:** Jira (subtareas, campos, comentarios) y Confluence (leer y publicar documentación).
- **Utilidades:** URL/Base64, hashes, JWT, puertos ocupados.
- **Diagnóstico:** `Doctor` revisa todo el entorno y `Config Validate` revisa la configuración.

> Este documento explica **cómo funciona, cómo configurarlo y cómo mantenerlo**. La referencia completa de
> invocación sin interacción (agentes, CI, scripts) está en [AGENTS.md](AGENTS.md). Para usarlo desde GitHub Copilot
> (agentes, prompts y skills en VS Code e IntelliJ): [docs/copilot.md](docs/copilot.md).

---

## 1. Instalación

Requisitos: Windows 10/11 y PowerShell 5.1 (viene con Windows) o PowerShell 7. **No requiere administrador.**

```powershell
cd C:\Projects\scripts-ps1
.\dev-tool.ps1 Install       # agrega esta carpeta al PATH de tu usuario
```

Abre una terminal nueva y escribe `dev-tool`. Si PowerShell no deja ejecutar scripts, ejecuta una vez
`Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`, o usa `dev-tool.cmd`, que funciona desde PowerShell o
`cmd.exe` sin tocar la política. `dev-tool Uninstall` lo quita del PATH.

## 2. Primer uso

1. `dev-tool Doctor`: muestra qué está bien y qué falta, con la sugerencia para cada punto.
2. `dev-tool Versions`: lista tus JDK y Mavens y te da el JSON para agregarlos a `config\settings.json`.
3. Completa `config\` (sección 6). VS Code autocompleta y valida cada archivo; `dev-tool Config Validate` lo
   comprueba desde la consola.
4. `dev-tool Env`: configura las variables (si hay varias versiones, pregunta cuál usar).
5. Si trabajas con varias empresas, define `config\profiles.json` y usa `dev-tool Profile Use -Name <empresa>`.

## 3. Cómo se usa

Hay dos formas de usar dev-tool:

- **Menú:** `dev-tool`. Cada área tiene su submenú y las opciones te piden los datos.
- **Comandos:** `dev-tool <Comando> <Acción> -Parametro valor`.

```powershell
dev-tool Help                                    # todos los comandos
dev-tool Help Kafka                              # acciones y parámetros de un comando
dev-tool Kafka Produce -Help                     # una acción
dev-tool Profile Use -Name empresa-a             # cambiar de empresa
dev-tool Env -JavaVersion 17                     # cambiar de JDK
dev-tool Port Who -Port 8080                     # quién usa el 8080
dev-tool Util Jwt -Text 'Bearer eyJ...'          # leer un token
```

| Opción global | Para qué |
|---|---|
| `-DryRun` | Muestra lo que haría sin cambiar nada |
| `-Quiet` | No muestra cada comando externo (igual quedan en el log) |
| `-NoEmoji` | Salida en texto plano |
| `-NonInteractive` | Nunca pregunta nada (sección 5.5) |
| `-Json` / `-ResultFile <ruta>` | Resultado en JSON con los datos de la acción (para scripts y agentes) |

Variables de entorno: `DEVTOOL_NONINTERACTIVE=1|0` y `DEVTOOL_EMOJI=1|0`.

## 4. Funciones principales

### 4.1 Perfiles por empresa (`config\profiles.json`)

```json
{ "profiles": [
  { "name": "empresa-a", "description": "Cliente A",
    "java": "17", "maven": "3.9.9", "mavenSettings": "empresa-a",
    "domainsFile": "domains-empresa-a.json", "installCerts": true,
    "proxy": { "http": "http://proxy.a.com:8080", "noProxy": "localhost,.a.com" },
    "env": { "NEXUS_USER": "mi.usuario" } }
] }
```

`dev-tool Profile Use -Name empresa-a` aplica en pasos:
1. Java y Maven.
2. `settings.xml` (el perfil de `maven-settings\`).
3. Proxy (`HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY`) y variables.
4. Certificados, si `installCerts` está activo o pasas `-InstallCerts`.
5. Registro del perfil activo.

Cualquier campo que el perfil omita se deja como está. Un perfil sin `proxy` quita las variables de proxy, y las
variables que puso el perfil anterior y el nuevo no define se eliminan. `Profile List` y `Profile Current`
muestran el estado.

### 4.2 Varias versiones de Java y Maven

`settings.json` tiene la lista `versions` de cada uno. Con varias versiones, `Env` pregunta cuál usar: la
`default` se elige con Enter, y en modo no interactivo se usa sin preguntar. `-JavaVersion` acepta el `name`, la
versión (`17`, `17.0.9`; `8` encuentra `1.8.0_x`) o la ruta. El PATH se guarda como `%JAVA_HOME%\bin`, así que
cambiar de versión solo cambia `JAVA_HOME`.

### 4.3 settings.xml por empresa

Un `settings.xml` por empresa en `config\maven-settings\`. `M2Settings Use -Profile x` respalda el actual y lo
reemplaza; `Save` guarda el actual como perfil nuevo; `Restore -Backup last` vuelve atrás (se conservan los
últimos `maxBackups`). El perfil activo se detecta comparando el contenido.

### 4.4 Certificados

`Certs` descarga la cadena TLS de cada dominio de `domains.json` y la importa con keytool. Si el certificado ya
está (por huella), se omite; si cambió, se reemplaza. Si el `cacerts` del JDK no es escribible (por ejemplo, un JDK
en `C:\Program Files`), se usa una copia de usuario y Java la lee vía `JAVA_TOOL_OPTIONS`. Así no hace falta ser
administrador.

### 4.5 Servicios: Redis, Kafka, H2

`Start` / `Stop` / `Status` / `Logs` en cada uno. El campo `window` de cada configuración decide cómo se levantan:

| `window` | Cómo se levanta |
|---|---|
| `auto` (default) | En ventana si lo usas tú; **sin ventana** si lo ejecuta un agente o un script |
| `visible` | Siempre en una ventana propia |
| `hidden` | Siempre sin ventana, con la salida en `%LOCALAPPDATA%\dev-tool\services\<servicio>.log` |

dev-tool guarda el PID de cada servicio que levanta. `Stop` detiene exactamente ese proceso, y si el arranque
falla, el error muestra el final del log. Kafka: el primer `Start` en modo KRaft formatea el storage. dev-tool
lanza Kafka con `java -cp libs\*` (no usa los `.bat` de `bin\windows`, que fallan con rutas largas y dependen de
`wmic`), y sus logs van a `logDir` (por defecto `%LOCALAPPDATA%\dev-tool\services\kafka-logs`). En Windows, Kafka se
cae al borrar un tópico (KAFKA-1194): `Kafka DeleteTopic` lo detecta, borra las carpetas del tópico y lo vuelve a
levantar. Redis: con builds de Cygwin (traen `cygwin1.dll`) la ruta de `configFile` se pasa como `/cygdrive/c/...`. H2: `Download` baja el jar; las consultas funcionan con el servidor arriba (por
TCP) o apagado (abre el archivo directamente).

### 4.6 Jira y Confluence

Se autentican con la cookie de sesión del navegador (`tenant.session.token`), compartida por Jira y Confluence.

**Cookie desactualizada:**
- **Detección:** la cookie trae su fecha de vencimiento, así que dev-tool avisa *"la cookie de sesión está
  vencida"* sin llamar a Jira. También detecta cuando Atlassian la rechaza (401 o redirección al login).
- **Ofrecimiento:** si estás tú del otro lado (o en el menú), pregunta *"¿Actualizarla ahora?"*. Para agentes, el
  error lleva el código `COOKIE_EXPIRED`.
- **Actualizarla:** en el navegador entra a Jira, F12 → *Application* → *Cookies* → tu sitio → copia el valor de
  `tenant.session.token`, y luego:

```powershell
dev-tool Jira SetCookie -FromClipboard     # o sin parámetros: la pide oculta (no se ve al pegar)
dev-tool Jira Cookie                       # estado sin red: vigente hasta / vencida desde
```

`SetCookie` verifica la cookie nueva contra Atlassian antes de guardarla y la escribe donde la lee la
configuración: la variable de usuario `JIRA_SESSION_TOKEN` o, si el JSON tiene el valor directo, el archivo
(también actualiza `confluence.json` si compartían la cookie). Nunca la muestra ni la escribe en el log.
`Doctor` avisa cuando faltan menos de 24 h.

Jira: subtareas (`-SummaryFile`
crea varias), actualizar campos y comentar sobre el ticket, sus subtareas o ambos (`-Target`). Confluence: leer
como Markdown, buscar y publicar `.md` (convertidos al formato de Confluence).

### 4.7 Utilidades y puertos

`Util`: URL encode/decode, Base64 (normal o URL-safe), hash/HMAC (hex o Base64) y JWT (fechas legibles, estado y
verificación de firma HS256/384/512). `Port`: quién usa un puerto (identifica Kafka, H2, Spring Boot…), liberarlo y
listar. No mata procesos del sistema.

### 4.8 Diagnóstico

- **`Doctor`** revisa:
  - PowerShell, la política de ejecución y si dev-tool está en el PATH;
  - la validez de cada archivo de configuración;
  - `JAVA_HOME`/`M2_HOME` y qué `java`/`mvn` usará una terminal nueva (detecta si otro JDK del PATH de sistema le
    gana al tuyo) y el truststore de usuario;
  - `settings.xml` y el perfil activo;
  - puertos duplicados entre servicios y servicios registrados;
  - si hay cookie de Atlassian.

  Con `-Online` también verifica la sesión de Jira/Confluence y los certificados. Cada punto trae la acción para
  corregirlo.
- **`Config Validate`** valida `config\*.json` contra sus esquemas: tipos, valores permitidos, claves
  obligatorias, y claves desconocidas (avisa de errores de tipeo como `bootstrapServr`).

## 5. Cómo funciona

### 5.1 Estructura

```
dev-tool.ps1               punto de entrada: interpreta argumentos, arma los pasos, resumen, JSON, exit code
dev-tool.cmd               lanzador (cmd.exe o política de ejecución restringida)
lib/Loader.ps1             carga los módulos en orden (falla si hay un .ps1 en lib\ que no está en la lista)
lib/core/                  salida con íconos, log, ejecución de comandos, pasos, errores, modo no interactivo
lib/registry/              registro de comandos, parser/validador de argumentos y ayuda
lib/java/                  JAVA_HOME/M2_HOME, versiones, certificados y truststore, settings.xml, perfiles
lib/services/              Redis, Kafka y H2 (ventana u ocultos: PID, log, espera y parada)
lib/atlassian/             cookie de sesión, cliente HTTP, Jira y Confluence
lib/utils/                 URL, Base64, hash/HMAC, JWT y puertos
lib/diagnostics/           esquemas de config, Doctor (un archivo de chequeos por área) y tareas de desarrollo
lib/menu/                  menús interactivos
                           Los archivos *Commands.ps1 registran los comandos de su área.
config/*.json              configuración (cada archivo apunta a su esquema con "$schema")
config/schemas/            esquemas JSON (autocompletado en VS Code y Config Validate)
config/maven-settings/     un settings.xml por empresa
config/sql/                scripts de inicialización de H2
tests/                     tests de Pester (dev-tool Dev Test)
tools/run-tests.ps1        ejecutor de Pester (lo usa Dev Test)
PSScriptAnalyzerSettings.psd1  reglas de análisis estático (dev-tool Dev Lint y VS Code)
```

### 5.2 Registro de comandos

Cada módulo declara al final sus comandos, acciones y parámetros:

```powershell
Register-DevToolCommand 'Kafka' 'Kafka local' -Group 'Servicios' -Menu { Show-KafkaMenu $ctx } -Actions @(
    New-DevToolAction 'CreateTopic' 'Crea un topico (idempotente)' -Effect write -Params @(
        New-DevToolParam Topic -Required -Help 'Nombre del topico'
        New-DevToolParam Partitions -Type int -Help 'Particiones'
    ) -Run { param($p, $ctx) New-KafkaTopic (Get-KafkaCtxConfig $ctx) $p.Topic $p.Partitions 0 }
)
```

`dev-tool.ps1` no declara parámetros propios: recibe todo y lo valida contra ese registro (nombres, tipos `string`,
`int`, `switch` y listas, valores permitidos, requeridos, alias, entrada por pipeline). Así un parámetro mal
escrito es siempre un error de uso claro (exit 2), y la ayuda (`Help`, `-Help`, `Help -Json`) sale siempre del mismo
lugar. Una acción puede tener varios pasos (`-Steps`), que se ejecutan y cronometran por separado.

**Para agregar un comando:**
1. Escribe la función en el módulo que corresponda.
2. Regístrala con `Register-DevToolCommand` / `New-DevToolAction`. La función devuelve sus datos (aparecen en
   `data` del JSON) y muestra su salida con `Write-Log`.
3. Si lleva configuración nueva, súmala al esquema de `config\schemas\`.
4. Agrega tests en `tests\` y corre `dev-tool Dev Test` y `dev-tool Dev Lint`.

### 5.3 Flujo de una ejecución

1. **Encabezado:** el comando tal como se invocó, con las claves y los tokens ocultos.
2. **Validación:** de argumentos contra el registro.
3. **Contexto:** settings.json, rutas de configuración y JDK activo.
4. **Plan de pasos:** cada paso se ejecuta y cronometra. Si uno falla, los siguientes quedan `⏭️ omitido`.
5. **Cierre:** resumen, `🎉 Terminado OK` o `❌ Terminado con errores`, JSON (si se pidió) y exit code.

### 5.4 Qué ves en pantalla y errores

- `▶️` programa externo, con `✅ OK` / `❌ FALLO`, el exit code y la duración.
- `🌐` llamada HTTP/TLS.
- `🚀` proceso nuevo (ventana o en segundo plano).
- `⚪` comprobación cuyo "no existe" es normal.
- Contraseñas, `-Key` y JWT nunca se muestran completos.
- **Si algo falla**, un bloque muestra:
  - el detalle, el archivo y la línea;
  - el comando que falló, con su salida;
  - una `💡 Sugerencia` para errores conocidos;
  - la ruta del log.
- **Exit codes:** **0** OK · **1** fallo al ejecutar · **2** error de uso.
- **En el menú**, un error no te saca: ves el bloque y sigues.

### 5.5 Modo no interactivo

Se activa con `-NonInteractive`, `-Json`, `DEVTOOL_NONINTERACTIVE=1`, o solo cuando la entrada está redirigida
(agentes, pipelines):

| Situación | Interactivo | No interactivo |
|---|---|---|
| Varias versiones de Java/Maven sin `-JavaVersion` | pregunta | usa la `default` y avisa |
| `Port Kill` sin `-Force` | pide confirmación | error de uso |
| `dev-tool` sin comando, o comando sin acción | abre el menú | error de uso con la lista de acciones |
| Producer/consumer de Kafka, `redis-cli`, shell de H2 | abre la consola | error de uso con la alternativa |
| Servicios con `window: auto` | ventana | sin ventana, con log |

### 5.6 Log y permisos

- **Log:** `%LOCALAPPDATA%\dev-tool\logs\<fecha>.log`. Se conserva 14 días; `dev-tool Logs` muestra el de hoy.
  Si esa carpeta no se puede crear o escribir (permisos, antivirus/EDR corporativo), dev-tool intenta
  `%TEMP%\dev-tool\logs` como respaldo; si tampoco funciona, el resultado `-Json`/`-ResultFile` trae el motivo en
  `logInitError` en vez de quedarse en silencio.
- **`dev-tool.cmd`** deja además `%LOCALAPPDATA%\dev-tool\logs\launch.log` con la hora de cada intento de
  lanzamiento y el exit code, escrito solo con comandos internos de `cmd.exe` (sin abrir otro proceso). Si un
  antivirus/EDR corporativo (CrowdStrike, Defender, AppLocker…) bloquea el lanzamiento de `powershell`/`pwsh` antes
  de que dev-tool pueda escribir nada, esta línea sigue quedando y sirve para cruzar la hora con el Visor de
  eventos de Windows o la consola de seguridad de la empresa.
- **Sin administrador:**
  - variables y PATH del usuario (`"scope": "User"`);
  - truststore de usuario para JDKs protegidos;
  - todo lo demás vive en tu perfil (`~\.m2`, `%USERPROFILE%\h2`, `%LOCALAPPDATA%\dev-tool`).
- **Firewall:** la primera vez que Kafka o H2 abren un puerto, el Firewall de Windows puede preguntar; puedes
  darle **Cancelar** y `localhost` sigue funcionando.

## 6. Configuración (`config\`)

Todas las rutas aceptan `%VARIABLES%` y pueden ser relativas al archivo. Cada archivo declara su esquema
(`"$schema": "./schemas/..."`): VS Code muestra la descripción de cada clave, autocompleta y marca errores.

| Archivo | Contenido principal |
|---|---|
| `settings.json` | `scope`; `java`/`maven` (`default`, `addToPath`, `versions[{name, home}]`); `mavenSettings` (`target`, `backupDir`, `profilesDir`, `maxBackups`); `discoveryPaths`; `certificates` (`domainsFile`, `keystore`, `storePassword`, `importChain`, `backup`, `timeoutSeconds`, `userTruststore`: `auto`/`always`/`never`, `truststoreEnvVar`) |
| `profiles.json` | `profiles[{name, description, java, maven, mavenSettings, domainsFile, installCerts, proxy{http,https,noProxy}, env{}}]` |
| `domains.json` | `domains`: `"host"`, `"host:puerto"`, `"https://host/..."` u `{host, port, alias, enabled}` |
| `maven-settings\*.xml` | un `settings.xml` por empresa (`localRepository` propio y credenciales con `${env.VAR}` recomendados) |
| `redis.json` | `home`, `serverExe`, `cliExe`, `configFile`, `host`, `port`, `password`, `startupTimeoutSeconds`, `window` |
| `kafka.json` | `home`, `mode` (`kraft`/`zookeeper`), `serverConfig`, `logDir`, `bootstrapServer`, `javaVersion`/`javaHome`, `defaultPartitions`, `defaultReplicationFactor`, `topics`, `startupTimeoutSeconds`, `window` |
| `h2.json` | `jar`, `version`, `javaVersion`, `baseDir`, `tcpPort` (9192), `webPort`, `tcpPassword`, `allowOthers`, `ifNotExists`, `default`, `databases[{name, user, password, urlOptions, initScripts}]`, `window` |
| `jira.json` / `confluence.json` | `baseUrl`, `email`, `cookieName`, `cookie` (`%JIRA_SESSION_TOKEN%`); Jira: `subtaskIssueType`; Confluence: `defaultSpace`, `defaultParentId`, `outputDir`, `documents[{file, title, space, parentId}]`. Ambos en `.gitignore` |

## 7. Mantenimiento

```powershell
dev-tool Dev Test                 # tests (Pester 5+): parser, utilidades, conversores, versiones, settings.xml,
                                  # truststore, esquemas, servicios en segundo plano y CLI de punta a punta
dev-tool Dev Test -Filter Jwt     # solo algunos
dev-tool Dev Test -OutFile junit.xml   # reporte para CI
dev-tool Dev Lint                 # PSScriptAnalyzer con PSScriptAnalyzerSettings.psd1
```

Se instalan una vez, sin administrador:

```powershell
Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck
Install-Module PSScriptAnalyzer -Scope CurrentUser
```

Convenciones:
- Los `.ps1` de `lib\` y `dev-tool.ps1` son ASCII; los emojis se generan desde su código y los acentos van en los `.md`.
- Los tests con acentos se guardan en UTF-8 con BOM.
- Las reglas excluidas del análisis están explicadas en `PSScriptAnalyzerSettings.psd1`.

## 8. Problemas comunes

| Síntoma | Causa / solución |
|---|---|
| `java` sigue siendo otra versión | Otro JDK en el PATH de sistema va antes. `dev-tool Doctor` lo detecta |
| "No se puede cargar el archivo dev-tool.ps1" | Política de ejecución: usa `dev-tool.cmd` o `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` |
| Jira/Confluence: "cookie vencida" | Copia una cookie nueva del navegador |
| Un servicio no levanta | `dev-tool <Servicio> Logs` (en modo oculto) o la ventana del servicio |
| "Address already in use" | `dev-tool Port Who -Port <n>` |
| Una clave de config "no hace nada" | `dev-tool Config Validate`: probablemente está mal escrita |
| Los íconos se ven como cuadros | `$env:DEVTOOL_EMOJI='0'` o usa Windows Terminal |
