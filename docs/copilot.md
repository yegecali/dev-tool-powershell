# GitHub Copilot con dev-tool (VS Code e IntelliJ)

Con un comando, cualquier proyecto en el que trabajes (por ejemplo el repo de un microservicio) queda configurado
para que GitHub Copilot use dev-tool: levantar Kafka o H2, cambiar de JDK o de `settings.xml`, revisar puertos,
trabajar con Jira y Confluence, etc.

```powershell
dev-tool Copilot Install -Path C:\repos\mi-servicio
```

## Qué copia (y qué no)

Copia a `<proyecto>\.github\` solo archivos de texto para Copilot, orientados a **usar** dev-tool:

| Tipo | Archivo en el proyecto | Para qué |
|---|---|---|
| Instrucciones | `instructions/dev-tool.instructions.md` | Copilot sabe que dev-tool existe, cómo llamarlo y sus reglas (`-Json`, `-DryRun`, cookie) |
| Agente `dev-tool` | `agents/dev-tool.agent.md` | Operar el entorno: Java/Maven, perfiles, settings.xml, certificados, Redis, Kafka, H2, puertos |
| Agente `atlassian` | `agents/atlassian.agent.md` | Jira (buscar, subtareas, campos, comentarios) y Confluence (leer, revisar, actualizar, crear páginas hijas) |
| Prompts | `prompts/*.prompt.md` | `/diagnostico`, `/cambiar-java-maven`, `/maven-settings`, `/cambiar-empresa`, `/redis-local`, `/h2-local`, `/kafka-local`, `/liberar-puerto`, `/jira-subtareas`, `/jira-actualizar`, `/confluence-revisar` |
| Skills | `skills/dev-tool-cli/` | Cómo invocar dev-tool, leer su JSON y reaccionar a los errores |
| | `skills/dev-tool-java-maven/` | Cambiar Java y Maven (por nombre, versión o **carpeta de otra instalación**), settings.xml (usar, respaldar, restaurar, guardar), perfiles por empresa, certificados |
| | `skills/dev-tool-servicios/` | Redis, H2 y Kafka: levantar, estado, logs, detener; tablas, consultas y scripts SQL en H2; tópicos y mensajes en Kafka |
| | `skills/atlassian-markdown/` | Markdown con paneles, estados, tablas y código para Jira y Confluence |
| Manifiesto | `dev-tool-copilot.json` | Qué instaló dev-tool (para actualizar y desinstalar sin tocar lo tuyo) |

**No copia los scripts de dev-tool ni su configuración.** Los archivos llaman a dev-tool en esta máquina:

- Si `dev-tool` está instalado (`pip install -e .`) y en el PATH, usan `dev-tool`.
- Si no, usan `python <ruta>\dev-tool.py` con la ruta completa (por ejemplo
  `python C:\Projects\scripts-ps1\dev-tool.py`).

Por eso, si mueves dev-tool de carpeta o cambias cómo lo tienes instalado, vuelve a ejecutar `Copilot Install`.
Tampoco aparecen rutas de binarios ni datos de la empresa: cada máquina tiene su propia configuración de
dev-tool y Copilot no la necesita. En una laptop corporativa con otras rutas funciona igual.

Recomendado: `dev-tool Install` una vez (agrega dev-tool al PATH del usuario) o `pip install -e .`, y después
`Copilot Install`, así los archivos usan `dev-tool` y sirven aunque dev-tool esté en otra carpeta en otra
máquina.

## Comandos

```powershell
dev-tool Copilot Install -Path C:\repos\mi-servicio              # todo
dev-tool Copilot Install -Path . -Only skills,prompts            # solo algunos tipos
dev-tool Copilot Install -Path C:\repos\mi-servicio -DryRun      # ver qué haría
dev-tool Copilot Status -Path C:\repos\mi-servicio               # qué hay instalado y si hay versión nueva
dev-tool Copilot Uninstall -Path C:\repos\mi-servicio            # quitar lo que instaló dev-tool
```

- Si el proyecto ya tiene un archivo con el mismo nombre (por ejemplo su propio `diagnostico.prompt.md`), **no se
  toca**; `-Force` lo reemplaza.
- Si editaste un archivo instalado (por ejemplo agregaste reglas de tu equipo al agente), reinstalar y desinstalar
  lo **conservan**; `-Force` lo pisa o lo borra.
- Los demás archivos de `.github` (workflows, `copilot-instructions.md` del proyecto) nunca se tocan.
- ¿Subirlo al repositorio del proyecto? Si tus compañeros también tienen dev-tool, sí. Si no, agrega
  `.github/agents/`, `.github/prompts/`, `.github/skills/`, `.github/instructions/dev-tool.instructions.md` y
  `.github/dev-tool-copilot.json` a tu `.git/info/exclude` para que queden solo en tu máquina.

> **Nota sobre los prompts (`prompts/*.prompt.md`):** corren en el "Local" chat de VS Code, que la propia
> documentación de VS Code marca como deprecado (eliminación anunciada para febrero de 2027), y recomienda
> migrar los prompts a *skills* para el harness nuevo ("Copilot"). Hoy funcionan sin problema con las
> versiones recientes de VS Code/IntelliJ; cuando ese cambio se concrete, los prompts de dev-tool van a
> necesitar convertirse en skills (los agentes `.agent.md` y las instrucciones `.instructions.md` no están
> afectados). Ver [prompt files](https://code.visualstudio.com/docs/copilot/customization/prompt-files) y
> [agent skills](https://code.visualstudio.com/docs/agent-customization/agent-skills) en la documentación de
> VS Code.

## VS Code

1. Extensiones **GitHub Copilot** y **GitHub Copilot Chat**, con sesión iniciada.
2. Abre el proyecto donde ejecutaste `Copilot Install`.
3. Abre el chat (`Ctrl+Alt+I`), modo **Agent**, y elige el agente `dev-tool` o `atlassian`. Escribe `/` para ver los
   prompts.
4. En **Chat: Configure… / Customizations** (engranaje del chat) ves las instrucciones, agentes, prompts y skills que
   cargó. Si las skills o los archivos de instrucciones no aparecen, actívalos en tu configuración de usuario:

   ```json
   "chat.useAgentSkills": true,
   "chat.promptFiles": true,
   "github.copilot.chat.codeGeneration.useInstructionFiles": true
   ```

   (En versiones recientes ya vienen activos; si alguno figura como desconocido, no hace falta.)
5. La primera vez que el agente ejecute dev-tool, VS Code pide permiso para usar la terminal. Si quieres, agrega una
   regla de auto-aprobación de terminal solo para comandos de lectura (`Doctor`, `Status`, `Help`, `Jira Search`…);
   no auto-apruebes los que cambian algo.

## IntelliJ IDEA (y otros IDE de JetBrains)

1. Plugin **GitHub Copilot** 1.18 o superior, con sesión iniciada.
2. Abre el proyecto donde ejecutaste `Copilot Install`.
3. En el chat de Copilot: **ícono de configuración → Customizations**. Verifica que estén habilitados los archivos de
   instrucciones, agentes, prompts y skills del proyecto.
4. Modo **Agent**, agente `dev-tool` o `atlassian`, y `/` para los prompts. IntelliJ pide confirmación antes de cada
   comando de terminal.

## Ejemplos de pedidos

```text
(agente dev-tool)   levanta Kafka y H2 y dime si responden
(agente dev-tool)   cambia a la configuración de empresa-b, muéstrame primero qué cambia
(agente dev-tool)   qué está usando el puerto 8080
(agente dev-tool)   cambia a Java 17 que tengo en D:\java\jdk-17.0.12
(agente dev-tool)   usa el settings.xml de empresa-a y si algo falla vuelve al anterior
(agente dev-tool)   levanta H2, muéstrame las tablas de demo y los 10 primeros clientes
/cambiar-java-maven
/h2-local
(agente atlassian)  busca mis tareas de KAN en estado Solicitado
(agente atlassian)  revisa esta página y agrega una sección de rollback: https://miempresa.atlassian.net/wiki/spaces/DEV/pages/123456/Arquitectura
/confluence-revisar
/jira-subtareas
```

## Personalizar

Las plantillas están en `copilot\templates\` del repositorio de dev-tool (`{{DEVTOOL}}` se reemplaza al instalar
por la forma de llamar a dev-tool). Si las cambias, `Copilot Status` en cada proyecto muestra "hay versión nueva" y
`Copilot Install` las actualiza.
