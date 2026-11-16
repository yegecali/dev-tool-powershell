---
agent: dev-tool
description: Cambia la versión de Java y/o Maven (por nombre, versión o carpeta de otra instalación)
argument-hint: versión o carpeta de Java y/o Maven (ej. 17, o D:\java\jdk-17)
---

Quiero cambiar Java y/o Maven: **${input:version:Versión o carpeta de Java/Maven (ej. "Java 17", "Maven 3.9.9", "D:\java\jdk-17")}**.
Usa la skill `dev-tool-java-maven`.

1. `{{DEVTOOL}} Versions -Json`: muéstrame las versiones configuradas, la activa y las encontradas en el equipo.
2. Arma el comando `{{DEVTOOL}} Env` con `-JavaVersion` y/o `-MavenVersion` (nombre, número de versión o la carpeta
   que te di) y ejecútalo con `-DryRun`. Dime qué cambiaría en `JAVA_HOME`, `M2_HOME` y `PATH`.
3. Con mi confirmación, ejecútalo sin `-DryRun` y verifica con `{{DEVTOOL}} Status -Json`.
4. Recuérdame abrir una terminal nueva (o reiniciar el IDE) para que tome los cambios.