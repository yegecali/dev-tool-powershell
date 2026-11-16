---
agent: dev-tool
description: Muestra qué proceso usa un puerto y lo libera si confirmo
argument-hint: número de puerto (8080, 9092...)
---

Revisa el puerto **${input:puerto:Puerto}**:

1. `{{DEVTOOL}} Port Who -Port <puerto> -Json`: dime el proceso, la app (Spring Boot, Kafka, H2...) y desde
   cuándo corre.
2. Si está ocupado, pregúntame si lo mato. Solo con mi confirmación: `{{DEVTOOL}} Port Kill -Port <puerto> -Force -Json`.
3. Nunca mates procesos marcados como `protected`.