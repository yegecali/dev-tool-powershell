---
agent: dev-tool
description: Levanta Kafka local, crea un tópico y prueba enviar y leer mensajes
argument-hint: nombre del tópico
---

Prueba Kafka local con el tópico **${input:topico:Nombre del tópico}**. Usa la skill `dev-tool-servicios`:

1. `{{DEVTOOL}} Kafka Start -Json` (espera a que responda).
2. `{{DEVTOOL}} Kafka CreateTopic -Topic <topico> -Partitions 3 -Json`.
3. Envía 3 mensajes de prueba con `{{DEVTOOL}} Kafka Produce -Topic <topico> -MessageFile <archivo>` (un mensaje por línea).
4. Léelos con `{{DEVTOOL}} Kafka Consume -Topic <topico> -FromBeginning -MaxMessages 3 -Json` y muéstrame partición y valor.
5. No borres el tópico ni detengas Kafka salvo que te lo pida.