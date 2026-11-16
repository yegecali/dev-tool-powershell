---
agent: dev-tool
description: Levanta H2 local y trabaja con sus tablas y datos (consultar, ejecutar SQL, scripts, respaldo)
argument-hint: qué hacer (ver tablas, consultar, cargar un script...)
---

Trabajo con H2 local: **${input:tarea:Qué hacer (ej. "ver las tablas de demo", "cargar datos.sql", "consultar clientes")}**.
Usa la skill `dev-tool-servicios`.

1. `{{DEVTOOL}} H2 Status -Json`: bases disponibles, si existen y su URL JDBC. Si falta el jar, `{{DEVTOOL}} H2 Download -Json`.
2. Si la base no existe, `{{DEVTOOL}} H2 Init -Database <base> -Json`. Si mi aplicación se va a conectar, `{{DEVTOOL}} H2 Start -Json`.
3. Según la tarea: `H2 Tables`, `H2 Describe -Table T`, `H2 Select -Table T -Limit 20`, `H2 Query -Sql "..."`
   (una sentencia) o `H2 RunScript -ScriptFile archivo.sql`. Muéstrame los resultados en una tabla.
4. Antes de modificar datos (INSERT/UPDATE/DELETE/DROP): muéstrame la sentencia, córrela con `-DryRun`, haz
   `{{DEVTOOL}} H2 Export -Database <base> -Json` si se pueden perder datos y espera mi confirmación.
5. Dame la URL JDBC y el usuario para mi aplicación si los necesito.