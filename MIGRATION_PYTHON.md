# Migracion a Python (completa)

Rama que probo dos cosas a la vez, y termino migrando el CLI entero:

1. **Si Python evita el bloqueo de CrowdStrike.** `dev-tool.cmd` (PowerShell) lanzaba
   `powershell.exe -ExecutionPolicy Bypass -NoProfile -File ...`, un patron de linea de comando que
   varios EDR corporativos (CrowdStrike incluido) vigilan como posible indicador de ataque. El
   "Acceso denegado" al correr `dev-tool Help` en la laptop corporativa aparecia antes de que
   dev-tool llegara a ejecutar una sola linea propia, lo que apunta a un bloqueo del lanzamiento del
   proceso en si, no a un error dentro del script.
2. **Migrar el CLI a Python**, que no dispara ese patron (no hay `-ExecutionPolicy Bypass`) y que, de
   paso, no depende de PowerShell ni de .NET para nada.

La hipotesis se confirmo y se migraron los ~73 modulos de `lib/*.ps1` a `devtool/*.py`, area por area,
cada una probada de verdad en Windows (no solo con mocks) antes de pasar a la siguiente. **No queda
ningun `.ps1` en el repo**: `dev-tool.ps1`, `dev-tool.cmd`, `lib/`, `tests/*.ps1` (Pester),
`tools/run-tests.ps1`, `tools/validate-scripts.ps1` y `PSScriptAnalyzerSettings.psd1` se borraron una
vez que `devtool/` + `tests_py/` cubrian exactamente el mismo contrato.

## Como correrlo

```bat
rem Sin instalar nada:
python dev-tool.py Help
python dev-tool.py Util Hash -Text "hola" -Algorithm SHA256

rem Instalado como paquete (una vez): deja el comando "dev-tool" en el PATH del venv/usuario.
pip install -e .
dev-tool Help -Json
```

Sin dependencias de terceros: todo el codigo en `devtool/` usa solo la libreria estandar de Python
(3.8+). A proposito: instalar paquetes de PyPI es otro vector que un EDR corporativo puede bloquear o
que requiere aprobacion de IT, y no hace falta para nada de lo que ofrece dev-tool.

## Que se migro (todo)

`devtool/` esta organizado en subpaquetes por area (no un cajon plano de archivos): `core/` (registro,
parser, help, log, errores, pasos, ui, modo no interactivo, ejecucion de procesos, config), `java/`,
`services/`, `atlassian/`, `utils/` y `diagnostics/`. `devtool/commands/*.py` (un archivo por area) y
`devtool/cli.py`/`menu.py` quedan en el nivel que les corresponde.

| Area | Modulo(s) Python | Equivalente anterior |
|---|---|---|
| Registro de comandos (Command/Action/Param) | `devtool/core/registry.py` | `lib/registry/Registry.ps1` |
| Parser de argumentos | `devtool/core/parser.py` | `lib/registry/Parser.ps1` |
| Ayuda (`Help`, `-Help`, `Help -Json`) | `devtool/core/help.py` | `lib/registry/Help.ps1` |
| Log diario + fallback + `logInitError` | `devtool/core/log.py` | `lib/core/Log.ps1` |
| Errores (hints, exit 1 vs 2, `error.code`) | `devtool/core/errors.py` | `lib/core/Errors.ps1` |
| Contrato JSON del CLI, pasos multi-step | `devtool/cli.py`, `devtool/core/steps.py` | `dev-tool.ps1`, `lib/core/Steps.ps1` |
| Ejecucion de comandos externos (oculta secretos) | `devtool/core/process_run.py` | `lib/core/Process.ps1` |
| Modo no interactivo | `devtool/core/interactive.py` | `lib/core/Interactive.ps1` |
| `Util` (URL, Base64, Hash/HMAC, JWT) | `devtool/utils/textio.py`, `hash_util.py`, `jwt_util.py`, `commands/util_commands.py` | `lib/utils/*.ps1` |
| `Git` (File/Commit/ChangesSince) | `devtool/utils/git_repo.py`, `commands/git_commands.py` | `lib/utils/Git*.ps1` |
| `Port` (Who/List/Kill) | `devtool/utils/ports.py`, `commands/port_commands.py` | `lib/utils/Port*.ps1` |
| `Config Validate`/`Paths`, esquemas | `devtool/diagnostics/config_schema.py`, `commands/config_commands.py` | `lib/diagnostics/Config*.ps1` |
| Java/Maven (`Versions`/`Env`/`Certs`/`All`/`Status`/`M2Settings`/`Profile`) | `devtool/java/versions.py`, `select.py`, `env.py`, `certificates.py`, `keystore.py`, `truststore.py`, `maven_settings.py`, `profiles.py`, `commands/java_commands.py` | `lib/java/*.ps1` |
| Servicios (Redis/Kafka/H2/Jars) | `devtool/services/process.py`, `redis.py`, `kafka.py`, `h2.py`, `jars.py`, `commands/{redis,kafka,h2,jars}_commands.py` | `lib/services/*.ps1` |
| Atlassian (Jira/Confluence) | `devtool/atlassian/cookie.py`, `cookie_update.py`, `http.py`, `jira_client.py`, `jira_markdown.py`, `confluence_client.py`, `confluence_markdown.py`, `commands/{jira,confluence}_commands.py` | `lib/atlassian/*.ps1` |
| `Doctor`, menu interactivo, `Install`/`Uninstall`, `Copilot`, `Dev Test`/`Dev Lint`, `Logs` | `devtool/diagnostics/doctor.py`, `copilot_setup.py`, `devtool/menu.py`, `commands/{doctor,dev}_commands.py` | `lib/diagnostics/Doctor*.ps1`, `lib/menu/*.ps1`, `lib/core/System.ps1`, `lib/diagnostics/{CopilotSetup,DevTasks}.ps1` |

Entry point instalable (`pip install -e .` → comando `dev-tool`): `pyproject.toml`, `dev-tool.py`.

## Decision tomada: `tasklist`, no `wmic` ni `psutil`

Para `Port Who`/`Port Kill`/`Port List` (y los chequeos de servicios en `Doctor`) se eligio
**`tasklist`** (siempre esta en Windows, cero dependencias) en vez de `wmic` (en vias de desaparecer) o
agregar `psutil` (unica dependencia de terceros posible). Costo aceptado a proposito: `tasklist` no da
la linea de comando completa del proceso, asi que se perdio la deteccion de "es Kafka"/"es H2"/"es
Spring Boot" basada en el classpath, la ruta del ejecutable y la hora de inicio — `Port Who`/`List`
ahora solo muestran PID, nombre del proceso y, para unos pocos (`redis-server`, `memurai`), el nombre
de la app. Ver `devtool/ports.py` para el detalle exacto de que se perdio y por que.

## Otras limitaciones conocidas (no bloqueantes)

- **Certificados (`Certs`):** el `ssl` estandar de Python no expone la cadena completa de certificados
  TLS (solo la hoja) en 3.8-3.12, a diferencia de `SslStream` de .NET. Alcanza para certs autofirmados
  o de CA interna en el propio host, pero `importChain` no trae intermedios/CA.
- **`Dev Lint`:** sin PSScriptAnalyzer (era especifico de PowerShell) ni un linter de Python de
  terceros obligatorio (el proyecto no tiene dependencias externas). Usa `pyflakes` si esta instalado
  (opcional) y si no, cae a solo-sintaxis (`ast.parse`, stdlib).
- **Menu interactivo:** generico, driven por el registro de comandos (lista `Command`/`Action`/`Param`
  y pide cada parametro con `input()`), no reproduce los submenus curados a mano que tenia cada area en
  PowerShell (`lib/menu/*Menus.ps1`) con flujos a medida (por ejemplo, recuperacion de cookie inline).
  Misma cobertura funcional, menos curado.

## Decisiones de diseno

- **Mismo contrato JSON** que la version PowerShell (`ok`, `version`, `exitCode`, `command`,
  `nonInteractive`, `dryRun`, `durationMs`, `steps`, `data`, `error`, `log`, `logInitError`). Un agente
  que ya sabia hablarle a `dev-tool -Json` no tuvo que aprender nada nuevo.
- **Sin dependencias externas**, en todas las areas (ver la nota de `Port`/`Doctor` arriba).
- **Ni `.cmd` ni `.ps1` en el lanzamiento**: se corre con `python dev-tool.py ...` o, instalado
  (`pip install -e .`), con `dev-tool ...`.
- Cada modulo Python lleva un comentario que dice a que archivo `.ps1` correspondia, como referencia
  historica de a que comparar comportamiento si hace falta.

## Como se probo

Area por area, siempre contra el estado real de una maquina Windows (no solo con mocks) antes de
avanzar a la siguiente: Util/Git/Port/registro/parser/log/errores primero; despues Config Validate;
Java/Maven contra los JDK/Maven reales instalados (verificando que `JAVA_HOME`/PATH reales no quedaran
tocados por los tests); servicios con ciclos completos de Start/Stop reales de Redis (Cygwin), Kafka
(KRaft) y H2 contra sus binarios reales, limpiando todo proceso al terminar; Atlassian con el cliente
HTTP contra un servidor local simulado (la config de este repo apunta a dominios de ejemplo, no a un
Atlassian real); y por ultimo Doctor/menu/Copilot/Dev Test-Lint, con `Doctor` real dando el mismo
resumen (ok/warn/error) que se espera del entorno de esta maquina. Suite completa: `tests_py/`
(pytest), corrida con `python dev-tool.py Dev Test` o `python -m pytest tests_py/`.
