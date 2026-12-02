# dev-tool

> **Migración completa a Python puro.** dev-tool se reescribió entero de PowerShell a Python
> (`devtool/`, sin dependencias de terceros): los 24 comandos y todas sus acciones tienen el mismo
> contrato que la versión anterior — ver [MIGRATION_PYTHON.md](MIGRATION_PYTHON.md) para el detalle de la
> migración y [CHANGELOG.md](CHANGELOG.md). Se corre con `python dev-tool.py ...` o, instalado, con
> `dev-tool ...`. Ya no hay `dev-tool.ps1`, `dev-tool.cmd` ni `lib/*.ps1` en el repo.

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

Requisitos: Windows 10/11 y Python 3.8+. **No requiere administrador.**

```powershell
cd C:\Projects\scripts-ps1
python dev-tool.py Install           # agrega esta carpeta al PATH de tu usuario
# o, instalado como paquete (deja el comando "dev-tool" en el PATH del venv/usuario):
pip install -e .
dev-tool Install
```

Abre una terminal nueva y escribe `dev-tool`. `dev-tool Uninstall` lo quita del PATH. Sin dependencias de
terceros: todo `devtool/` usa solo la librería estándar de Python.

Mismo contrato JSON que la versión anterior en PowerShell (`ok`, `exitCode`, `data`, `error`, `log`,
`logInitError`…), así que un agente que ya sabía hablarle a `dev-tool -Json` no tiene que aprender nada
nuevo — ver [AGENTS.md](AGENTS.md). Tests: `tests_py/` (pytest; sección 7).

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
python dev-tool.py Help                          # todos los comandos
python dev-tool.py Help Kafka                    # acciones y parámetros de un comando
python dev-tool.py Kafka Produce -Help           # una acción
python dev-tool.py Profile Use -Name empresa-a   # cambiar de empresa
python dev-tool.py Env -JavaVersion 17           # cambiar de JDK
python dev-tool.py Port Who -Port 8080           # quién usa el 8080
python dev-tool.py Util Jwt -Text 'Bearer eyJ...' # leer un token
```

Con `pip install -e .` instalado, cambia `python dev-tool.py` por `dev-tool` en los ejemplos de arriba (y
en el resto de este documento).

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
  - la versión de Python y si dev-tool está en el PATH;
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
dev-tool.py                   punto de entrada: interpreta argumentos, arma los pasos, resumen, JSON, exit code
pyproject.toml                entry point "dev-tool" (pip install -e .)
devtool/cli.py                 main(): parseo de globals, log, invocación, resumen, JSON, exit code
devtool/menu.py                menú interactivo (driven por el registro: lista comandos/acciones y pide
                              cada parámetro con input())
devtool/core/                  registro de comandos (registry.py), parser/validador de argumentos
                              (parser.py), ayuda (help.py), log diario + fallback (log.py),
                              errores/hints/exit codes (errors.py), pasos (steps.py), íconos/salida
                              (ui.py), modo no interactivo (interactive.py), ejecución de comandos
                              externos (process_run.py), config.py, runtime.py
devtool/java/                  JAVA_HOME/M2_HOME, versiones (versions.py), selección (select.py),
                              variables (env.py), certificados y truststore (certificates.py,
                              keystore.py, truststore.py), settings.xml (maven_settings.py), perfiles
                              por empresa (profiles.py)
devtool/services/               Redis, Kafka, H2 y apps .jar (redis.py, kafka.py, h2.py, jars.py; proceso
                              en común —ventana u oculto, PID, log, espera y parada— en process.py)
devtool/atlassian/              cookie de sesión y su actualización (cookie.py, cookie_update.py),
                              cliente HTTP (http.py), Jira y Confluence (jira_client.py,
                              jira_markdown.py, confluence_client.py, confluence_markdown.py:
                              Markdown↔ADF/storage)
devtool/utils/                  URL/Base64 (textio.py), hash/HMAC (hash_util.py), JWT (jwt_util.py),
                              puertos (ports.py) y git (git_repo.py)
devtool/diagnostics/            esquemas de config (config_schema.py), Doctor (doctor.py, reusa las
                              demás áreas) y setup de Copilot (copilot_setup.py)
devtool/commands/*.py          cada módulo registra los comandos de su área (un archivo por área:
                              java_commands.py, redis_commands.py, kafka_commands.py, h2_commands.py,
                              jars_commands.py, jira_commands.py, confluence_commands.py,
                              config_commands.py, doctor_commands.py, dev_commands.py, git_commands.py,
                              port_commands.py, util_commands.py, atlassian_common.py)
config/*.json                configuración (cada archivo apunta a su esquema con "$schema")
config/schemas/               esquemas JSON (autocompletado en VS Code y Config Validate)
config/maven-settings/        un settings.xml por empresa
config/sql/                   scripts de inicialización de H2
tests_py/                     tests de pytest (dev-tool Dev Test)
```

### 5.2 Registro de comandos

Cada módulo de `devtool/commands/` declara al importarse sus comandos, acciones y parámetros:

```python
register_command(Command(
    name="Kafka", help="Kafka local", group="Servicios",
    actions=[
        Action(
            name="CreateTopic", help="Crea un topico (idempotente)", effect="write",
            params=[
                Param("Topic", required=True, help="Nombre del topico"),
                Param("Partitions", type="int", help="Particiones"),
            ],
            run=lambda p, ctx: create_kafka_topic(get_kafka_ctx_config(ctx), p["Topic"], p.get("Partitions"), 0),
        ),
    ],
))
```

`dev-tool.py` no declara parámetros propios: recibe todo y lo valida contra ese registro (nombres, tipos
`string`, `int`, `switch` y listas, valores permitidos, requeridos, alias, entrada por pipeline). Así un
parámetro mal escrito es siempre un error de uso claro (exit 2), y la ayuda (`Help`, `-Help`, `Help -Json`)
sale siempre del mismo lugar. Una acción puede tener varios pasos (`steps=[...]`), que se ejecutan y
cronometran por separado.

**Para agregar un comando:**
1. Escribe la función en el módulo `devtool/*.py` que corresponda (o uno nuevo).
2. Regístrala con `register_command(Command(...))` en `devtool/commands/<área>_commands.py`. La función
   devuelve sus datos (aparecen en `data` del JSON) y muestra su salida con `ui.write_log`.
3. Si lleva configuración nueva, súmala al esquema de `config\schemas\`.
4. Agrega tests en `tests_py\` y corre `dev-tool Dev Test` y `dev-tool Dev Lint`.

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
- **Por qué Python:** el lanzador anterior (`dev-tool.cmd` → `powershell.exe -ExecutionPolicy Bypass
  -NoProfile -File ...`) es un patrón de línea de comando que varios EDR corporativos (CrowdStrike incluido)
  vigilan como posible indicador de ataque. `python dev-tool.py ...` no dispara ese patrón (no hay
  `-ExecutionPolicy Bypass`) y tampoco depende de PowerShell ni de .NET — ver
  [MIGRATION_PYTHON.md](MIGRATION_PYTHON.md) para el detalle de esa decisión.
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
dev-tool Dev Test                     # tests (pytest): parser/registry, utilidades, Java/Maven, servicios,
                                       # Jira/Confluence, Doctor, menú y CLI de punta a punta
dev-tool Dev Test -Filter Jwt         # solo algunos
dev-tool Dev Test -OutFile junit.xml  # reporte para CI
dev-tool Dev Lint                     # pyflakes si está instalado, o solo sintaxis (ast.parse) si no
```

`Dev Test` corre `tests_py/` con pytest. Se instala una vez, sin administrador:

```powershell
python -m pip install pytest --quiet
python -m pytest tests_py/ -v         # tambien se puede correr pytest directamente
```

Convenciones:
- `devtool/` no tiene dependencias de terceros, a propósito (ver [MIGRATION_PYTHON.md](MIGRATION_PYTHON.md)).
- Cada módulo nuevo en `devtool/` lleva un comentario que dice a qué equivalente anterior corresponde
  (histórico; útil al comparar comportamiento).

## 8. Problemas comunes

| Síntoma | Causa / solución |
|---|---|
| `java` sigue siendo otra versión | Otro JDK en el PATH de sistema va antes. `dev-tool Doctor` lo detecta |
| "python no se reconoce como comando" | Instala Python 3.8+ y abre una terminal nueva, o usa la ruta completa al `python.exe` |
| Jira/Confluence: "cookie vencida" | Copia una cookie nueva del navegador |
| Un servicio no levanta | `dev-tool <Servicio> Logs` (en modo oculto) o la ventana del servicio |
| "Address already in use" | `dev-tool Port Who -Port <n>` |
| Una clave de config "no hace nada" | `dev-tool Config Validate`: probablemente está mal escrita |
| Los íconos se ven como cuadros | `$env:DEVTOOL_EMOJI='0'` o usa Windows Terminal |
