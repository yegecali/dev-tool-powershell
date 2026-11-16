Subtarea creada desde dev-tool.
Ejecutar **mvn clean verify** con JDK 21 y adjuntar el resultado.

```bash
export JAVA_HOME=/opt/jdk-21.0.12
mvn -B clean verify -Dmaven.compiler.release=21
mvn -B dependency:tree -Dverbose > dependency-tree.txt
```

:::info
Antes de ejecutar, confirmar que `java -version` muestra **21.0.12** y que el `settings.xml` activo es el de *empresa-a*.
:::

| Paso | Responsable | Resultado esperado |
|---|---|---|
| Compilar con JDK 21 | Equipo Backend | BUILD SUCCESS sin warnings de compatibilidad |
| Ejecutar pruebas | QA | 0 failures, 0 errors |

Estado actual: {status:process|blue}  Siguiente: {status:pendiente|yellow}

# Evidencias

- Log completo de `mvn clean verify`
- Reporte de Surefire (`target/surefire-reports`)
- Captura de `java -version` en el ambiente