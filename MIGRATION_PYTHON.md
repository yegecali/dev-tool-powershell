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

```bat
dev-tool.cmd Help
dev-tool.cmd Util Hash -Text "hola" -Algorithm SHA256
dev-tool.cmd Util Jwt -Text "<token>"
dev-tool.cmd Help -Json
```

Sin dependencias de terceros: todo el codigo en `devtool/` usa solo la libreria estandar de Python
(3.8+). Esto es a proposito: instalar paquetes de PyPI es otro vector que un EDR corporativo puede
bloquear o que requiere aprobacion de IT, y no hacia falta para lo que esta migrado hasta ahora.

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

## Que falta (en este orden, segun lo que probablemente mas se usa)

- **Port / Doctor / Config Validate**: utilidades de diagnostico, sin dependencias de Java.
- **Git** (File/Commit/ChangesSince): usa el `git` CLI via subprocess, bajo riesgo.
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

## Decisiones de diseno

- **Mismo contrato JSON** que la version PowerShell (`ok`, `version`, `exitCode`, `command`,
  `nonInteractive`, `dryRun`, `durationMs`, `steps`, `data`, `error`, `log`) mas el `logInitError` que
  se agrego primero en la version PowerShell (ver CHANGELOG.md) y aqui desde el dia uno. Un agente que
  ya sabe hablarle a `dev-tool -Json` no tiene que aprender nada nuevo.
- **Sin dependencias externas** (ver arriba).
- **`dev-tool.ps1` y `lib/*.ps1` se quedan intactos** en esta rama: `dev-tool-ps.cmd` sigue
  lanzando la version PowerShell completa para lo que todavia no esta en Python. `dev-tool.cmd` ahora
  lanza Python. Cuando la migracion este completa, se decide si `lib/*.ps1` se borra o se deja como
  referencia.
- Cada modulo Python tiene un comentario que dice a que archivo `.ps1` corresponde, para poder
  comparar comportamiento linea por linea mientras se sigue portando.

## Limitacion de esta sesion

Este trabajo se hizo en un contenedor Linux: todo lo que no toca Windows (parser, help, logging,
errores, JSON, `Util` entero) esta probado de verdad en este sesion (casos de exito, de error, codigos
de salida, el fallback de log). Lo que si depende de Windows (registro, certificados, PATH, servicios)
no se puede probar aqui y queda sin verificar hasta que alguien lo corra en una maquina Windows real.
