---
agent: dev-tool
description: Cambia, respalda o restaura el settings.xml de Maven
argument-hint: qué hacer (usar el de empresa-a, volver al anterior, respaldar...)
---

Sobre mi `settings.xml` de Maven: **${input:accion:Qué quieres hacer (ej. "usar el de empresa-a", "volver al anterior")}**.
Usa la skill `dev-tool-java-maven`.

1. `{{DEVTOOL}} M2Settings List -Json`: dime qué settings.xml tengo activo y qué perfiles hay.
2. Según lo que pedí:
   - Cambiar de empresa: `{{DEVTOOL}} M2Settings Use -Profile <perfil>` (respalda el actual).
   - Volver atrás: `{{DEVTOOL}} M2Settings Backups -Json` y `{{DEVTOOL}} M2Settings Restore -Backup <last|n>`.
   - Respaldar: `{{DEVTOOL}} M2Settings Backup`.
   - Guardar el actual como perfil: `{{DEVTOOL}} M2Settings Save -Profile <nombre>`.
3. Primero con `-DryRun`; con mi confirmación, de verdad. Al final muéstrame el perfil activo.