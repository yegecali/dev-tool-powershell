"""Comando Kafka. Equivalente a lib/services/KafkaCommands.ps1."""

from devtool.services.kafka import (
    get_kafka_ctx_config,
    new_kafka_topic,
    new_kafka_topics_from_config,
    receive_kafka_message,
    remove_kafka_topic,
    send_kafka_message,
    show_kafka_status,
    show_kafka_topic,
    show_kafka_topics,
    start_kafka_server,
    stop_kafka_server,
)
from devtool.core.registry import Action, Command, Param, register_command
from devtool.services.process import show_managed_service_log

register_command(
    Command(
        name="Kafka", help="Kafka local (KRaft o ZooKeeper): broker, topicos, producer y consumer", group="Servicios",
        actions=[
            Action(name="Start", help="Levanta el broker (y ZooKeeper en modo zookeeper) y espera a que responda",
                   effect="window", run=lambda p, ctx: start_kafka_server(get_kafka_ctx_config(ctx))),
            Action(name="Stop", help="Detiene el broker (PID registrado o busqueda del proceso java)", effect="write",
                   run=lambda p, ctx: stop_kafka_server(get_kafka_ctx_config(ctx))),
            Action(name="Status", help="Estado del broker y del proceso registrado", run=lambda p, ctx: show_kafka_status(get_kafka_ctx_config(ctx))),
            Action(name="Logs", help="Ultimas lineas del log del broker (modo oculto)",
                   params=[Param("Lines", type="int", default=60, help="Cantidad de lineas")],
                   run=lambda p, ctx: show_managed_service_log("kafka", p.get("Lines") or 60)),
            Action(name="ListTopics", help="Lista los topicos (sin los internos)", run=lambda p, ctx: show_kafka_topics(get_kafka_ctx_config(ctx))),
            Action(name="DescribeTopic", help="Particiones y replicas de un topico",
                   params=[Param("Topic", required=True, help="Nombre del topico")],
                   run=lambda p, ctx: show_kafka_topic(get_kafka_ctx_config(ctx), p.get("Topic"))),
            Action(name="CreateTopic", help="Crea un topico (idempotente)", effect="write",
                   params=[Param("Topic", required=True, help="Nombre del topico"),
                           Param("Partitions", type="int", help="Particiones (default: defaultPartitions de kafka.json)"),
                           Param("ReplicationFactor", type="int", help="Factor de replicacion (default: defaultReplicationFactor)")],
                   run=lambda p, ctx: new_kafka_topic(get_kafka_ctx_config(ctx), p.get("Topic"), p.get("Partitions") or 0, p.get("ReplicationFactor") or 0)),
            Action(name="CreateTopics", help="Crea los topicos definidos en kafka.json", effect="write",
                   run=lambda p, ctx: new_kafka_topics_from_config(get_kafka_ctx_config(ctx))),
            Action(name="DeleteTopic", help="Borra un topico y sus mensajes (sin confirmacion)", effect="write",
                   params=[Param("Topic", required=True, help="Nombre del topico")],
                   run=lambda p, ctx: remove_kafka_topic(get_kafka_ctx_config(ctx), p.get("Topic"))),
            Action(name="Produce", help="Envia mensajes y termina (sin mensajes abre un producer interactivo)", effect="write",
                   params=[Param("Topic", required=True, help="Nombre del topico"),
                           Param("Message", type="string[]", no_split=True, help="Mensaje (texto; admite varios)"),
                           Param("MessageFile", help="Archivo con un mensaje por linea"),
                           Param("WithKey", type="switch", help="Interpreta cada mensaje como clave:valor")],
                   examples=['dev-tool Kafka Produce -Topic pedidos -Message "{\\"id\\":1}"',
                             "dev-tool Kafka Produce -Topic pedidos -MessageFile .\\mensajes.txt"],
                   run=lambda p, ctx: send_kafka_message(get_kafka_ctx_config(ctx), p.get("Topic"), p.get("Message"),
                                                          with_key=bool(p.get("WithKey")), message_file=p.get("MessageFile"))),
            Action(name="Consume", help="Lee hasta N mensajes y termina (sin -MaxMessages abre un consumer continuo)",
                   params=[Param("Topic", required=True, help="Nombre del topico"),
                           Param("MaxMessages", type="int", help="Cantidad maxima de mensajes (timeout 10 s)"),
                           Param("FromBeginning", type="switch", help="Leer desde el inicio del topico"),
                           Param("Group", help="Consumer group")],
                   run=lambda p, ctx: receive_kafka_message(get_kafka_ctx_config(ctx), p.get("Topic"), from_beginning=bool(p.get("FromBeginning")),
                                                             group=p.get("Group"), max_messages=p.get("MaxMessages") or 0)),
        ],
    )
)
