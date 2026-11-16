---
name: dev-tool-servicios
description: Levantar, revisar, operar y detener Redis, H2 y Kafka locales con dev-tool (estado, logs, tablas y consultas SQL en H2, tópicos y mensajes en Kafka). Úsala cuando haya que usar una base H2, Redis o Kafka en local para desarrollar o probar.
---

# Redis, H2 y Kafka locales con dev-tool

Todos los comandos: `{{DEVTOOL}} <Servicio> <Acción> ... -Json`.

**Cómo corren:** `Start` levanta el servicio **en segundo plano** (sin ventana), espera a que el puerto responda y
devuelve su estado. Si no levanta, el error trae el final del log en `error.failedOutput`. `Stop` detiene exactamente
el proceso que levantó dev-tool. El servicio sigue vivo después del comando; si el entorno mata los procesos hijos
al terminar, pide a la persona que lo levante desde su terminal.

Siempre: `Status` antes de usar un servicio, `Start` si `running` es `false`, y `Logs` si algo falla.

## Redis

| Tarea | Comando | `data` |
|---|---|---|
| Estado | `{{DEVTOOL}} Redis Status -Json` | `running`, `host`, `port`, `ping` (`PONG` si responde), `binaryExists`, `service.pid` |
| Levantar | `{{DEVTOOL}} Redis Start -Json` | igual que `Status` |
| Últimas líneas del log | `{{DEVTOOL}} Redis Logs -Lines 50 -Json` | líneas del log |
| Detener | `{{DEVTOOL}} Redis Stop -Json` | — |

- Conexión para la aplicación: `host` y `port` del `Status` (por defecto `127.0.0.1:6379`, sin contraseña).
- `Redis Cli` es **interactivo**: no lo uses. Para comprobar que Redis responde, `Status` hace `PING`. Si la persona
  necesita ejecutar comandos de Redis a mano, indícale `{{DEVTOOL}} Redis Cli` para su propia terminal.
- Es Redis de desarrollo **sin persistencia**: al detenerlo se pierden los datos.

## H2 (base de datos SQL en archivo)

Cada base tiene un nombre (`demo`, …); `-Database` es opcional (usa la default). La mayoría de las consultas
funcionan **con el servidor apagado** (abren el archivo directamente); con el servidor arriba van por TCP.

| Tarea | Comando | `data` |
|---|---|---|
| Estado, bases, URL JDBC y tamaño | `{{DEVTOOL}} H2 Status -Json` | `running`, `tcpPort`, `consoleUrl`, `databases[{name, url, user, exists, sizeBytes}]` |
| Levantar servidor TCP + consola web | `{{DEVTOOL}} H2 Start -Json` | |
| Bajar el jar de H2 (si `Status` dice que falta) | `{{DEVTOOL}} H2 Download -Json` | |
| Crear/inicializar la base con sus scripts | `{{DEVTOOL}} H2 Init -Database demo -Json` | |
| Listar tablas | `{{DEVTOOL}} H2 Tables -Database demo -Json` | `[{TABLE_SCHEMA, TABLE_NAME, …}]` |
| Columnas de una tabla | `{{DEVTOOL}} H2 Describe -Database demo -Table CLIENTE -Json` | `[{COLUMN_NAME, DATA_TYPE, IS_NULLABLE, …}]` |
| Primeras filas | `{{DEVTOOL}} H2 Select -Database demo -Table CLIENTE -Limit 20 -Json` | filas (objetos columna → valor) |
| Una sentencia SQL | `{{DEVTOOL}} H2 Query -Database demo -Sql "SELECT * FROM CLIENTE WHERE ID = 1" -Json` | filas, o `{updateCount}` para INSERT/UPDATE/DDL |
| Ejecutar un archivo .sql | `{{DEVTOOL}} H2 RunScript -Database demo -ScriptFile datos.sql -Json` | |
| Respaldo (dump SQL) | `{{DEVTOOL}} H2 Export -Database demo -Json` | `{database, file}` |
| Logs del servidor | `{{DEVTOOL}} H2 Logs -Lines 50 -Json` | |
| Detener | `{{DEVTOOL}} H2 Stop -Json` | |

- `H2 Query` ejecuta **una** sentencia. Para varias, escríbelas en un `.sql` y usa `RunScript`.
- Antes de un `UPDATE`, `DELETE`, `DROP` o `INSERT`: córrelo con `-DryRun` (no ejecuta lo que no sea SELECT),
  muéstrale la sentencia a la persona y haz un `Export` si se van a perder datos.
- Para la aplicación usa la `url` de `Status` (`jdbc:h2:tcp://localhost:<puerto>/<base>`) con el `user` indicado;
  requiere `H2 Start`.
- `H2 Console` abre la consola web en el navegador de la persona; `H2 Shell` es interactivo: no lo uses.

## Kafka (modo KRaft, sin ZooKeeper)

| Tarea | Comando | `data` |
|---|---|---|
| Estado | `{{DEVTOOL}} Kafka Status -Json` | `running`, `bootstrap`, `logDir`, `service` |
| Levantar (la primera vez formatea el storage) | `{{DEVTOOL}} Kafka Start -Json` | |
| Tópicos | `{{DEVTOOL}} Kafka ListTopics -Json` | nombres |
| Detalle de un tópico | `{{DEVTOOL}} Kafka DescribeTopic -Topic pedidos -Json` | líneas (particiones, líder, réplicas) |
| Crear un tópico (idempotente) | `{{DEVTOOL}} Kafka CreateTopic -Topic pedidos -Partitions 3 -Json` | |
| Crear los tópicos de la configuración | `{{DEVTOOL}} Kafka CreateTopics -Json` | |
| Enviar un mensaje | `{{DEVTOOL}} Kafka Produce -Topic pedidos -Message "hola" -Json` | `{topic, sent}` |
| Enviar varios (uno por línea) | `{{DEVTOOL}} Kafka Produce -Topic pedidos -MessageFile mensajes.txt -Json` | |
| Con clave (`clave:valor` por línea) | `... Kafka Produce -Topic pedidos -MessageFile mensajes.txt -WithKey -Json` | |
| Leer mensajes | `{{DEVTOOL}} Kafka Consume -Topic pedidos -FromBeginning -MaxMessages 10 -Json` | `[{timestamp, partition, key, value}]` (espera hasta 10 s) |
| Leer con un grupo de consumo | `... Kafka Consume -Topic pedidos -Group mi-grupo -MaxMessages 10 -Json` | |
| Borrar un tópico | `{{DEVTOOL}} Kafka DeleteTopic -Topic pedidos -Json` | `{deleted, brokerRestarted}` |
| Logs del broker | `{{DEVTOOL}} Kafka Logs -Lines 50 -Json` | |
| Detener | `{{DEVTOOL}} Kafka Stop -Json` | |

- `bootstrap` (por defecto `localhost:9092`) es lo que va en `spring.kafka.bootstrap-servers`.
- Mensajes JSON: escríbelos en un archivo (uno por línea) con `-MessageFile`; por la línea de comandos las comillas
  se pierden.
- `Consume` siempre con `-MaxMessages`; sin él es interactivo.
- `DeleteTopic` borra sin confirmación: confírmalo con la persona. En Windows Kafka se cae al borrar un tópico;
  dev-tool lo detecta, limpia y lo vuelve a levantar (~20 s, `brokerRestarted: true`).

## Puertos ocupados

Si `Start` falla porque el puerto está en uso: `{{DEVTOOL}} Port Who -Port 9092 -Json` muestra el proceso y la app.
Solo con confirmación de la persona: `{{DEVTOOL}} Port Kill -Port 9092 -Force -Json`.
