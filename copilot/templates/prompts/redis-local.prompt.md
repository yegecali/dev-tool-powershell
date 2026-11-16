---
agent: dev-tool
description: Levanta Redis local, verifica que responde y da los datos de conexión
---

Necesito Redis local. Usa la skill `dev-tool-servicios`.

1. `{{DEVTOOL}} Redis Status -Json`. Si `running` es `false`, `{{DEVTOOL}} Redis Start -Json`.
2. Confirma que `ping` es `PONG`. Si no levanta, muéstrame `{{DEVTOOL}} Redis Logs -Lines 30 -Json` y, si el puerto
   está ocupado, `{{DEVTOOL}} Port Who -Port <puerto> -Json`.
3. Dame host y puerto para mi aplicación (por ejemplo `spring.data.redis.host` / `port`).
4. No lo detengas salvo que te lo pida (`{{DEVTOOL}} Redis Stop -Json`).