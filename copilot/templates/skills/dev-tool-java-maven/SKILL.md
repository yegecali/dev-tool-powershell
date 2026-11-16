---
name: dev-tool-java-maven
description: Cambiar la versión de Java (JAVA_HOME) y de Maven (M2_HOME) con dev-tool, por nombre, por versión o por la carpeta de otra instalación; cambiar, respaldar y restaurar el settings.xml de Maven; aplicar el perfil completo de una empresa; instalar certificados en el JDK. Úsala cuando haya que cambiar o revisar Java, Maven o el settings.xml.
---

# Java, Maven y settings.xml con dev-tool

Todos los comandos: `{{DEVTOOL}} <Comando> ... -Json`. Lo que cambia algo, primero con `-DryRun`.
Los cambios de `JAVA_HOME`, `M2_HOME` y `PATH` son de usuario y **solo los ven las terminales nuevas**: avísale a la
persona que abra una terminal (o reinicie el IDE) después de cambiarlos.

## 1. Ver qué hay

| Qué | Comando | `data` |
|---|---|---|
| Versiones configuradas y otras encontradas en el equipo | `{{DEVTOOL}} Versions -Json` | `java.configured[]`, `java.discovered[]`, igual para `maven` (cada una con `name`, `version`, `home`, `exists`, `default`, `active`) |
| Variables actuales y herramientas en el PATH | `{{DEVTOOL}} Status -Json` | `JAVA_HOME`, `M2_HOME`, `java`, `mvn`, certificados |
| Diagnóstico (un JDK distinto gana en el PATH, settings.xml roto…) | `{{DEVTOOL}} Doctor -Json` | `checks[]` con `fix` |

## 2. Cambiar Java y/o Maven

`-JavaVersion` y `-MavenVersion` aceptan:

| Forma | Ejemplo |
|---|---|
| Nombre configurado (de `Versions`) | `-JavaVersion 21`, `-MavenVersion 3.9.9` |
| Número de versión | `-JavaVersion 17.0.9`, `-JavaVersion 8` (encuentra `1.8.0_x`) |
| **Carpeta de otra instalación** (aunque no esté configurada) | `-JavaVersion "D:\java\jdk-17.0.12"`, `-MavenVersion "D:\tools\apache-maven-3.9.9"` (también vale la carpeta `bin`) |

```powershell
{{DEVTOOL}} Env -JavaVersion 21 -DryRun -Json                                   # ver qué cambia
{{DEVTOOL}} Env -JavaVersion 21 -Json                                           # solo Java
{{DEVTOOL}} Env -MavenVersion 3.9.9 -Json                                       # solo Maven
{{DEVTOOL}} Env -JavaVersion "D:\java\jdk-17.0.12" -MavenVersion "D:\tools\apache-maven-3.8.8" -Json
{{DEVTOOL}} Env -UseDefault -Json                                               # las default de la configuración
```

- Si la versión pedida no existe, el error lista las disponibles. Si pasas una carpeta sin `bin\java.exe` /
  `bin\mvn.cmd`, el error lo dice.
- Para usar una carpeta nueva de forma permanente con un nombre corto, la persona debe agregarla a la configuración
  de dev-tool; mientras tanto, la ruta funciona igual.
- Después de cambiar, verifica con `{{DEVTOOL}} Status -Json` (`JAVA_HOME` / `M2_HOME`) y recuerda abrir una
  terminal nueva.

## 3. settings.xml de Maven (`~\.m2\settings.xml`)

Cada empresa tiene su settings.xml guardado como **perfil**. Cambiar de perfil siempre respalda el actual.

| Tarea | Comando |
|---|---|
| Ver el settings.xml actual, el perfil activo y los perfiles disponibles | `{{DEVTOOL}} M2Settings List -Json` |
| Usar el settings.xml de una empresa | `{{DEVTOOL}} M2Settings Use -Profile empresa-a -Json` |
| Respaldar el actual | `{{DEVTOOL}} M2Settings Backup -Json` |
| Ver los respaldos (1 = el más reciente) | `{{DEVTOOL}} M2Settings Backups -Json` |
| Volver al anterior | `{{DEVTOOL}} M2Settings Restore -Backup last -Json` |
| Restaurar uno concreto | `-Backup 2` (número de la lista), `-Backup <nombre del archivo>` o `-Backup <ruta>` |
| Guardar el settings.xml actual como perfil nuevo | `{{DEVTOOL}} M2Settings Save -Profile mi-empresa -Json` (`-Force` si ya existe) |

- No edites `~\.m2\settings.xml` a mano para cambiar de empresa: usa `Use` (deja respaldo) o `Restore`.
- Si la persona te da un settings.xml nuevo, pídele que lo copie a `~\.m2\settings.xml` y luego guárdalo como perfil
  con `M2Settings Save -Profile <nombre>`; así queda disponible para `Use`.
- Las credenciales del settings.xml van como `${env.VARIABLE}`; nunca las escribas literales.

## 4. Todo de una vez: perfil de empresa

Un perfil agrupa JDK + Maven + settings.xml + variables de entorno (+ certificados) de una empresa.

```powershell
{{DEVTOOL}} Profile List -Json                                   # perfiles y cuál está activo
{{DEVTOOL}} Profile Current -Json
{{DEVTOOL}} Profile Use -Name empresa-b -DryRun -Json            # muestra cada paso
{{DEVTOOL}} Profile Use -Name empresa-b -Json
{{DEVTOOL}} Profile Use -Name empresa-b -InstallCerts -Json      # además instala sus certificados
```

## 5. Certificados en el JDK (cacerts)

Para errores `PKIX path building failed` / `unable to find valid certification path` al bajar dependencias:

```powershell
{{DEVTOOL}} Certs -DryRun -Json                 # en el JDK activo: qué se importaría
{{DEVTOOL}} Certs -Json
{{DEVTOOL}} Certs -JavaVersion 17 -Json         # en otro JDK configurado
{{DEVTOOL}} Certs -JavaVersion all -Json        # en todos
```

`data` lista por dominio `status` (`Ya existe`, `Importado`, `ERROR conexion`…). Si no hay permisos sobre el cacerts
del JDK, dev-tool usa un truststore de usuario automáticamente.

`{{DEVTOOL}} All -JavaVersion 21 -MavenVersion 3.9.9 -Json` hace Env + Certs en un paso.
