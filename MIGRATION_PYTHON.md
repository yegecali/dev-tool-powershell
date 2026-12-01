# Migracion a Python

Rama experimental para probar dos cosas a la vez:

1. **Si Python evita el bloqueo de CrowdStrike.** `dev-tool.cmd` (PowerShell) lanzaba
   `powershell.exe -ExecutionPolicy Bypass -NoProfile -File ...`, un patron de linea de comando que
   varios EDR corporativos (CrowdStrike incluido) vigilan como posible indicador de ataque. El
   "Acceso denegado" al correr `dev-tool Help` en la laptop corporativa aparecia antes de que
   dev-tool llegara a ejecutar una sola linea propia, lo que apunta a un bloqueo del lanzamiento del
   proceso en si, no a un error dentro del script.
2. **Migrar el CLI a Python**, que no dispara ese patron (no hay `-ExecutionPolicy Bypass`, y el
   `.cmd` lanza `python`/`py` con el script como unico argumento) y que, de paso, no depende de
   PowerShell ni de .NET para nada.

**Antes de invertir en migrar los ~30 modulos restantes, probar esto en la laptop corporativa:**
`dev-tool.cmd Help`. Si ya no sale "Acceso denegado" ni se activa CrowdStrike, confirma la hipotesis
y vale la pena seguir portando el resto. Si igual se bloquea, el problema es otra cosa (política de
ejecución de scripts/interpretes en general) y conviene hablarlo con IT/seguridad antes de seguir.

## Como probarlo

Ya no hay `dev-tool.cmd` ni ningun `.ps1` involucrado en el lanzamiento (se quito a pedido explicito:
nada de batch ni PowerShell). Dos formas de correrlo, ambas Python puro:

```bat
rem Sin instalar nada:
python dev-tool.py Help
python dev-tool.py Util Hash -Text "hola" -Algorithm SHA256

rem Instalado como paquete (una vez): deja el comando "dev-tool" en el PATH del venv/usuario.
pip install -e .
dev-tool Help -Json
```

Sin dependencias de terceros: todo el codigo en `devtool/` usa solo la libreria estandar de Python
(3.8+). Esto es a proposito: instalar paquetes de PyPI es otro vector que un EDR corporativo puede
bloquear o que requiere aprobacion de IT, y no hacia falta para lo que esta migrado hasta ahora
(ver la nota sobre `Ports`/`services`/`Doctor` mas abajo: ahi es donde esta decision se vuelve dificil).

## Que esta migrado

| Area | Estado | Modulo Python |
|---|---|---|
| Registro de comandos (Command/Action/Param) | OK | `devtool/registry.py` |
| Parser de argumentos (igual contrato: tipos, `-Nombre:valor`, listas por coma, requeridos) | OK | `devtool/parser.py` |
| Ayuda (`Help`, `-Help`, `Help -Json` con el mismo catalogo) | OK | `devtool/help.py` |
| Log diario + fallback a `%TEMP%` + `logInitError` | OK | `devtool/log.py` |
| Errores (hints, exit 1 vs 2, `error.code`) | OK | `devtool/errors.py` |
| JSON de resultado (mismo esquema que la version PowerShell: `ok`, `exitCode`, `data`, `error`, `log`, `logInitError`...) | OK | `devtool/cli.py` |
| `Util` completo (UrlEncode/Decode, B64Encode/Decode, Hash/HMAC, Jwt) | OK | `devtool/commands/util_commands.py`, `devtool/textio.py`, `devtool/hash_util.py`, `devtool/jwt_util.py` |
| Ejecucion de comandos externos (ocultar secretos, `last_failure` para `error.failedCommand/failedOutput`) | OK | `devtool/process_run.py` |
| `Git` completo (File/Commit/ChangesSince) | OK, probado contra este mismo repo | `devtool/commands/git_commands.py`, `devtool/git_repo.py` |
| Entry point instalable (`pip install -e .` → comando `dev-tool`), sin `.cmd` ni `.ps1` | OK | `pyproject.toml`, `dev-tool.py` |

## Que falta (en este orden, segun lo que probablemente mas se usa)

- **`Port`** (Who/List/Kill) y **`Doctor`/`Config Validate`**: ver la nota de diseno sobre `wmic` vs
  una dependencia como `psutil` mas abajo — es la primera decision que hay que tomar antes de seguir.
- **Java/Maven** (`Versions`, `Env`, `Certs`, `M2Settings`, `Profile`): necesita `winreg` para
  detectar JDKs instalados, `certutil`/keystore de Java para certificados, y tocar PATH/variables de
  usuario. Esto es Windows-especifico: como este contenedor es Linux, no se puede probar de verdad
  hasta que alguien lo corra en Windows.
- **Servicios** (Redis, Kafka, H2): manejo de procesos en segundo plano, puertos, logs. Tambien
  necesita probarse en Windows.
- **Atlassian** (Jira/Confluence): el Markdown-a-ADF y las llamadas HTTP son portables sin problema;
  lo unico delicado es donde se guarda la cookie (`JIRA_SESSION_TOKEN` o archivo de config).
- **Menus interactivos**: deliberadamente fuera de alcance por ahora. AGENTS.md ya pide siempre
  `Comando Accion` explicitos y `-NonInteractive`/`-Json`, que es exactamente lo que este CLI resuelve
  primero. Si hace falta un menu para uso humano, se agrega despues.

## Decision pendiente: `wmic`/`tasklist` vs una dependencia (`psutil`)

`Port Who`/`Port Kill`/`Port List` (y `Doctor`, que revisa servicios) necesitan, para cada PID que
escucha en un puerto: nombre del proceso, **linea de comando completa** (para distinguir "es Kafka"
de "es H2" de "es un Spring Boot cualquiera") y ruta del ejecutable. La version PowerShell lo saca de
`Get-CimInstance Win32_Process` / `Get-Process`. Sin PowerShell y sin dependencias de terceros, las
opciones en Python puro son:

- **`wmic process get CommandLine,ExecutablePath ...`** (via `subprocess`): funciona en Windows 10/11
  tal como estan hoy, pero Microsoft lo viene marcando como obsoleto hace años y lo ha venido quitando
  de instalaciones nuevas; no hay garantia de que siga estando en la laptop corporativa.
- **`tasklist`**: siempre esta, pero no da la linea de comando completa, asi que la deteccion de
  "es Kafka" / "es H2" / etc. se perderia (solo quedaria el nombre del proceso, p.ej. "java" a secas).
- **Agregar `psutil`** (unica dependencia de terceros de todo el proyecto): es la forma robusta y
  multiplataforma de conseguir esto, pero rompe el principio de "cero dependencias" que se eligio
  justamente para minimizar lo que un antivirus/EDR corporativo podria objetar (un paquete nuevo de
  PyPI es otra superficie a aprobar).

No tome esta decision por mi cuenta porque cambia el principio de diseno de todo lo que falta migrar
(Port, Doctor, y los chequeos de servicios). Ver la pregunta que le hice a la persona en el chat.

## Decisiones de diseno

- **Mismo contrato JSON** que la version PowerShell (`ok`, `version`, `exitCode`, `command`,
  `nonInteractive`, `dryRun`, `durationMs`, `steps`, `data`, `error`, `log`) mas el `logInitError` que
  se agrego primero en la version PowerShell (ver CHANGELOG.md) y aqui desde el dia uno. Un agente que
  ya sabe hablarle a `dev-tool -Json` no tiene que aprender nada nuevo.
- **Sin dependencias externas** (ver la decision pendiente arriba sobre `Port`/`Doctor`).
- **Ni `.cmd` ni `.ps1` en el lanzamiento**: no quedo ningun `dev-tool.cmd`/`dev-tool-ps.cmd`. Se
  corre con `python dev-tool.py ...` o, instalado (`pip install -e .`), con `dev-tool ...`.
- **`dev-tool.ps1` y `lib/*.ps1` TODAVIA estan en el repo, a proposito, aunque ya no hay ningun
  lanzador que los use.** No se borran mientras les falte reemplazo en Python (ahora mismo: Java/Maven,
  servicios, Jira/Confluence, Port, Doctor — la mayor parte del CLI). Borrarlos ahora dejaria esos
  comandos sin existir en ningun lado. Se van borrando area por area, a medida que cada una tenga su
  equivalente en Python probado.
- Cada modulo Python tiene un comentario que dice a que archivo `.ps1` corresponde, para poder
  comparar comportamiento linea por linea mientras se sigue portando.

## Limitacion de esta sesion

Este trabajo se hizo en un contenedor Linux: todo lo que no toca Windows (parser, help, logging,
errores, JSON, `Util` entero) esta probado de verdad en este sesion (casos de exito, de error, codigos
de salida, el fallback de log). Lo que si depende de Windows (registro, certificados, PATH, servicios)
no se puede probar aqui y queda sin verificar hasta que alguien lo corra en una maquina Windows real.
