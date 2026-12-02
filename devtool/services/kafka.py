"""Kafka local (KRaft o ZooKeeper): config, arranque/parada, topicos, producer y consumer.

Equivalente a lib/services/KafkaConfig.ps1, KafkaServer.ps1, KafkaTopics.ps1 y KafkaMessages.ps1.
"""

import glob
import os
import re
import time
from dataclasses import dataclass
from typing import List, Optional

from devtool.core import runtime, ui
from devtool.core.config import get_config_value, read_json_file, read_value_file, resolve_config_path
from devtool.java.versions import resolve_tool_java_home
from devtool.core.process_run import format_command_line, run_native, write_command_end, write_command_start
from devtool.services.process import (
    get_managed_service_info,
    start_console_window,
    start_managed_service,
    stop_managed_service,
    test_tcp_port,
    wait_managed_service,
)


@dataclass
class KafkaConfig:
    home: str
    bin_dir: str
    lib_dir: str
    log_dir: str
    mode: str
    server_config: str
    zookeeper_config: str
    zookeeper_port: int
    bootstrap: str
    broker_host: str
    broker_port: int
    java_home: Optional[str]
    timeout_sec: int
    partitions: int
    replication_factor: int
    topics: list
    window: str


def get_kafka_config(path: str, fallback_java_home: Optional[str] = None, java_versions=None) -> KafkaConfig:
    json_obj = read_json_file(path)
    config_dir = os.path.dirname(os.path.abspath(path))
    home = resolve_config_path(get_config_value(json_obj, "home"), config_dir)
    if not home:
        raise Exception("kafka.json: falta 'home' (carpeta raiz de Kafka).")

    mode = str(get_config_value(json_obj, "mode", "kraft")).lower()
    if mode not in ("kraft", "zookeeper"):
        raise Exception("kafka.json: 'mode' debe ser 'kraft' o 'zookeeper'.")

    server_config = resolve_config_path(get_config_value(json_obj, "serverConfig"), home)
    if not server_config:
        kraft3 = os.path.join(home, "config", "kraft", "server.properties")
        server_config = kraft3 if (mode == "kraft" and os.path.isfile(kraft3)) else os.path.join(home, "config", "server.properties")

    bootstrap = get_config_value(json_obj, "bootstrapServer", "localhost:9092")
    first = bootstrap.split(",")[0].strip()
    broker_host, _, broker_port = first.rpartition(":")
    java_home = resolve_tool_java_home(json_obj, config_dir, fallback_java_home, java_versions or [], "kafka.json")

    return KafkaConfig(
        home=home, bin_dir=os.path.join(home, "bin", "windows"), lib_dir=os.path.join(home, "libs"),
        log_dir=resolve_config_path(get_config_value(json_obj, "logDir", r"%LOCALAPPDATA%\dev-tool\services\kafka-logs"), config_dir),
        mode=mode, server_config=server_config,
        zookeeper_config=resolve_config_path(get_config_value(json_obj, "zookeeperConfig", r"config\zookeeper.properties"), home),
        zookeeper_port=int(get_config_value(json_obj, "zookeeperPort", 2181)),
        bootstrap=bootstrap, broker_host=broker_host, broker_port=int(broker_port),
        java_home=java_home, timeout_sec=int(get_config_value(json_obj, "startupTimeoutSeconds", 60)),
        partitions=int(get_config_value(json_obj, "defaultPartitions", 1)),
        replication_factor=int(get_config_value(json_obj, "defaultReplicationFactor", 1)),
        topics=get_config_value(json_obj, "topics", []) or [], window=get_config_value(json_obj, "window", "auto"),
    )


def get_kafka_ctx_config(ctx) -> KafkaConfig:
    return get_kafka_config(ctx["kafkaConfigPath"], ctx.get("javaHome"), ctx.get("javaVersions"))


_KAFKA_MAIN_CLASSES = {
    "kafka-server-start": "kafka.Kafka",
    "zookeeper-server-start": "org.apache.zookeeper.server.quorum.QuorumPeerMain",
    "kafka-storage": "kafka.tools.StorageTool",
    "kafka-topics": "org.apache.kafka.tools.TopicCommand",
    "kafka-console-producer": "org.apache.kafka.tools.ConsoleProducer",
    "kafka-console-consumer": "org.apache.kafka.tools.consumer.ConsoleConsumer",
}


def _get_kafka_main_class(cfg: KafkaConfig, name: str) -> str:
    bat = os.path.join(cfg.bin_dir, name + ".bat")
    if os.path.isfile(bat):
        with open(bat, "r", encoding="utf-8", errors="replace") as fh:
            m = re.search(r'kafka-run-class\.bat"?(?:\s+%\S+%)*\s+([A-Za-z][\w.]+)', fh.read())
        if m:
            return m.group(1)
    if name in _KAFKA_MAIN_CLASSES:
        return _KAFKA_MAIN_CLASSES[name]
    raise Exception("No se encontro {} (ni una clase conocida para '{}'). Revisa 'home' en kafka.json.".format(bat, name))


def _get_kafka_java_exe(cfg: KafkaConfig) -> str:
    if cfg.java_home:
        java = os.path.join(cfg.java_home, "bin", "java.exe")
        if not os.path.isfile(java):
            raise Exception("JDK invalido para Kafka: {}".format(cfg.java_home))
        return java
    import shutil

    found = shutil.which("java")
    if not found:
        raise Exception("Kafka necesita Java: define java.versions en settings.json o javaVersion/javaHome en kafka.json.")
    return found


def get_kafka_java_command(cfg: KafkaConfig, name: str, arguments: Optional[List[str]] = None, server: bool = False):
    arguments = list(arguments or [])
    if not os.path.isdir(cfg.lib_dir):
        raise Exception("No se encontro {}. Revisa 'home' en kafka.json.".format(cfg.lib_dir))
    cls = _get_kafka_main_class(cfg, name)
    if server:
        jvm = ["-Xmx1G", "-Xms1G", "-server", "-XX:+UseG1GC", "-XX:MaxGCPauseMillis=20",
               "-XX:InitiatingHeapOccupancyPercent=35", "-XX:+ExplicitGCInvokesConcurrent"]
    else:
        jvm = ["-Xmx256M", "-Dstdout.encoding=UTF-8", "-Dstderr.encoding=UTF-8"]
    log4j2 = os.path.join(cfg.home, "config", "log4j2.yaml" if server else "tools-log4j2.yaml")
    log4j1 = os.path.join(cfg.home, "config", "log4j.properties" if server else "tools-log4j.properties")
    if os.path.isfile(log4j2):
        jvm.append("-Dlog4j2.configurationFile={}".format(log4j2))
    elif os.path.isfile(log4j1):
        jvm.append("-Dlog4j.configuration=file:{}".format(log4j1.replace("\\", "/")))
    if server:
        os.makedirs(cfg.log_dir, exist_ok=True)
        jvm.append("-Dkafka.logs.dir={}".format(cfg.log_dir))
    args = jvm + ["-cp", os.path.join(cfg.lib_dir, "*"), cls] + arguments
    return {"file_path": _get_kafka_java_exe(cfg), "argument_list": args}


def _kafka_version(cfg: KafkaConfig):
    matches = glob.glob(os.path.join(cfg.lib_dir, "kafka-clients-*.jar"))
    if not matches:
        return None
    name = os.path.basename(matches[0])
    m = re.match(r"^kafka-clients-(\d+\.\d+(\.\d+)?)", name)
    if not m:
        return None
    return tuple(int(p) for p in m.group(1).split("."))


def get_kafka_property_flag(cfg: KafkaConfig, kind: str) -> str:
    v = _kafka_version(cfg)
    if v and v >= (4, 1):
        return "--{}-property".format(kind)
    return "--property"


def invoke_kafka_tool(cfg: KafkaConfig, name: str, arguments: Optional[List[str]] = None):
    c = get_kafka_java_command(cfg, name, arguments)
    return run_native(c["file_path"], c["argument_list"])


def start_kafka_tool_window(cfg: KafkaConfig, title: str, name: str, arguments: Optional[List[str]] = None):
    c = get_kafka_java_command(cfg, name, arguments)
    return start_console_window(title, c["file_path"], c["argument_list"], cfg.home)


def assert_kafka_running(cfg: KafkaConfig) -> None:
    if not test_tcp_port(cfg.broker_host, cfg.broker_port):
        raise Exception("Kafka no responde en {}. Levantalo primero (accion Start).".format(cfg.bootstrap))


def select_kafka_output(lines: List[str]) -> List[str]:
    return [l for l in lines if l.strip() and not re.match(r"^\s*(\[\d{4}-|WARN|SLF4J|log4j|Picked up)", l)]


def _get_properties_value(path: str, key: str) -> Optional[str]:
    if not os.path.isfile(path):
        return None
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            m = re.match(r"^\s*{}\s*[=:]\s*(.*)$".format(re.escape(key)), line)
            if m:
                return m.group(1).strip().replace("\\\\", "\\")
    return None


def _get_kafka_data_dirs(cfg: KafkaConfig) -> List[str]:
    log_dirs = _get_properties_value(cfg.server_config, "log.dirs") or _get_properties_value(cfg.server_config, "log.dir") or "/tmp/kafka-logs"
    dirs = []
    for d in [x.strip() for x in log_dirs.split(",") if x.strip()]:
        if d.startswith("/"):
            drive = os.path.splitdrive(cfg.home)[0]
            dirs.append(drive + d.replace("/", "\\"))
        elif not os.path.isabs(d):
            dirs.append(os.path.join(cfg.home, d))
        else:
            dirs.append(d)
    return dirs


def initialize_kafka_storage(cfg: KafkaConfig) -> None:
    data_dirs = _get_kafka_data_dirs(cfg)
    directory = data_dirs[0] if data_dirs else None
    if directory and os.path.isfile(os.path.join(directory, "meta.properties")):
        return
    ui.write_log("Formateando storage KRaft en {}".format(directory))
    res = invoke_kafka_tool(cfg, "kafka-storage", ["random-uuid"])
    lines = select_kafka_output(res.output)
    uuid = lines[-1].strip() if lines else None
    if not uuid:
        raise Exception("No se pudo generar el cluster id con kafka-storage random-uuid.")
    format_args = ["format", "-t", uuid, "-c", cfg.server_config, "--ignore-formatted"]
    if not _get_properties_value(cfg.server_config, "controller.quorum.voters"):
        format_args.append("--standalone")
    res = invoke_kafka_tool(cfg, "kafka-storage", format_args)
    if res.exit_code != 0:
        raise Exception("kafka-storage format fallo: {}".format(" ".join(res.output)))
    ui.write_log("Storage formateado (cluster id {}).".format(uuid), "Ok")


def start_kafka_server(cfg: KafkaConfig):
    ui.write_log("Levantando Kafka ({}) en {}".format(cfg.mode, cfg.bootstrap), "Step")
    if not os.path.isfile(cfg.server_config):
        raise Exception("No existe el server.properties: {}".format(cfg.server_config))
    if test_tcp_port(cfg.broker_host, cfg.broker_port):
        ui.write_log("Kafka ya esta escuchando en {}.".format(cfg.bootstrap), "Warn")
        return get_kafka_status(cfg)
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se levantaria Kafka con {}".format(cfg.server_config))
        return None

    if cfg.mode == "zookeeper":
        if test_tcp_port("localhost", cfg.zookeeper_port):
            ui.write_log("ZooKeeper ya esta corriendo en el puerto {}.".format(cfg.zookeeper_port), "Ok")
        else:
            c = get_kafka_java_command(cfg, "zookeeper-server-start", [cfg.zookeeper_config], server=True)
            zk = start_managed_service("kafka-zookeeper", c["file_path"], c["argument_list"], working_directory=cfg.home,
                                        window_mode=cfg.window, title="ZooKeeper", batch=True)
            wait_managed_service("kafka-zookeeper", zk, lambda: test_tcp_port("localhost", cfg.zookeeper_port), cfg.timeout_sec, "ZooKeeper")
            ui.write_log("ZooKeeper levantado.", "Ok")
    else:
        initialize_kafka_storage(cfg)

    c = get_kafka_java_command(cfg, "kafka-server-start", [cfg.server_config], server=True)
    broker = start_managed_service("kafka", c["file_path"], c["argument_list"], working_directory=cfg.home,
                                    window_mode=cfg.window, title="Kafka", batch=True)
    wait_managed_service("kafka", broker, lambda: test_tcp_port(cfg.broker_host, cfg.broker_port), cfg.timeout_sec, "Kafka")
    ui.write_log("Logs del broker: {}".format(cfg.log_dir))
    ui.write_log("Kafka levantado ({}).".format(cfg.bootstrap), "Ok")
    return get_kafka_status(cfg)


def _kill_java_processes_running_class(class_name: str, label: str) -> None:
    """Busca procesos java.exe cuya linea de comandos contenga la clase dada (tasklist no trae la
    linea de comandos, a diferencia de Get-CimInstance Win32_Process: se usa WMIC si existe, o se
    reporta que no se pudo buscar por nombre de clase).
    """
    res = run_native("wmic", ["process", "where", "name='java.exe'", "get", "processid,commandline", "/format:csv"], allow_failure=True, silent=True)
    if res.exit_code != 0:
        ui.write_log("{} no esta corriendo (o no se pudo buscar por linea de comandos; wmic no disponible).".format(label), "Warn")
        return
    found = False
    for line in res.output:
        if re.search(r"\b{}\b".format(re.escape(class_name)), line):
            m = re.search(r",(\d+),?\s*$", line.strip())
            if not m:
                continue
            pid = int(m.group(1))
            found = True
            if runtime.dry_run:
                ui.write_log("[DRY-RUN] Se detendria {} (PID {})".format(label, pid))
                continue
            run_native("taskkill.exe", ["/PID", str(pid), "/F"], allow_failure=True, silent=True)
            ui.write_log("{} detenido (PID {}).".format(label, pid), "Ok")
    if not found:
        ui.write_log("{} no esta corriendo.".format(label), "Warn")


def stop_kafka_server(cfg: KafkaConfig) -> None:
    ui.write_log("Deteniendo Kafka", "Step")
    targets = [{"service": "kafka", "name": "Kafka", "cls": "kafka.Kafka"}]
    if cfg.mode == "zookeeper":
        targets.append({"service": "kafka-zookeeper", "name": "ZooKeeper", "cls": "QuorumPeerMain"})
    for t in targets:
        stop_managed_service(t["service"], fallback=lambda t=t: _kill_java_processes_running_class(t["cls"], t["name"]))


def get_kafka_status(cfg: KafkaConfig) -> dict:
    zk = test_tcp_port("localhost", cfg.zookeeper_port) if cfg.mode == "zookeeper" else None
    return {
        "running": test_tcp_port(cfg.broker_host, cfg.broker_port), "bootstrap": cfg.bootstrap, "mode": cfg.mode,
        "zookeeperRunning": zk, "home": cfg.home, "homeExists": os.path.isdir(cfg.lib_dir), "serverConfig": cfg.server_config,
        "javaHome": cfg.java_home, "logDir": cfg.log_dir, "service": get_managed_service_info("kafka"),
    }


def show_kafka_status(cfg: KafkaConfig) -> dict:
    ui.write_log("Estado de Kafka ({})".format(cfg.mode), "Step")
    s = get_kafka_status(cfg)
    ui.write_log("Home: {} {}".format(cfg.home, "(ok)" if s["homeExists"] else "(NO EXISTE libs)"))
    ui.write_log("Config: {}".format(cfg.server_config))
    if cfg.mode == "zookeeper":
        ui.write_log("ZooKeeper :{} -> {}".format(cfg.zookeeper_port, "arriba" if s["zookeeperRunning"] else "abajo"),
                     "Ok" if s["zookeeperRunning"] else "Warn")
    ui.write_log("Broker {} -> {}".format(cfg.bootstrap, "arriba" if s["running"] else "abajo"), "Ok" if s["running"] else "Warn")
    if s["service"]["managed"]:
        log_part = ", log: {}".format(s["service"]["log"]) if s["service"]["log"] else ""
        ui.write_log("Proceso registrado: PID {} ({}){}".format(s["service"]["pid"], s["service"]["mode"], log_part))
    return s


# ---- Topicos ----

def get_kafka_topics(cfg: KafkaConfig) -> List[str]:
    assert_kafka_running(cfg)
    res = invoke_kafka_tool(cfg, "kafka-topics", ["--bootstrap-server", cfg.bootstrap, "--list"])
    if res.exit_code != 0:
        raise Exception("No se pudo listar topicos: {}".format(" ".join(res.output)))
    return [t for t in select_kafka_output(res.output) if not t.startswith("__")]


def show_kafka_topics(cfg: KafkaConfig) -> List[str]:
    ui.write_log("Topicos en {}".format(cfg.bootstrap), "Step")
    topics = get_kafka_topics(cfg)
    if not topics:
        ui.write_log("No hay topicos.", "Warn")
    for t in topics:
        ui.write_log(t)
    return topics


def new_kafka_topic(cfg: KafkaConfig, topic: str, partitions: int = 0, replication_factor: int = 0) -> dict:
    if not topic:
        raise Exception("Falta el nombre del topico (-Topic).")
    if partitions <= 0:
        partitions = cfg.partitions
    if replication_factor <= 0:
        replication_factor = cfg.replication_factor
    assert_kafka_running(cfg)
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se crearia '{}' ({} particiones, RF {})".format(topic, partitions, replication_factor))
        return None
    res = invoke_kafka_tool(cfg, "kafka-topics", [
        "--bootstrap-server", cfg.bootstrap, "--create", "--if-not-exists",
        "--topic", topic, "--partitions", str(partitions), "--replication-factor", str(replication_factor),
    ])
    if res.exit_code != 0:
        raise Exception("No se pudo crear '{}': {}".format(topic, " ".join(select_kafka_output(res.output))))
    ui.write_log("Topico '{}' listo ({} particiones, RF {}).".format(topic, partitions, replication_factor), "Ok")
    return {"topic": topic, "partitions": partitions, "replicationFactor": replication_factor}


def new_kafka_topics_from_config(cfg: KafkaConfig) -> List[dict]:
    ui.write_log("Creando topicos definidos en kafka.json", "Step")
    if not cfg.topics:
        ui.write_log("kafka.json no tiene 'topics'.", "Warn")
        return []
    created = []
    for t in cfg.topics:
        name = t if isinstance(t, str) else t.get("name")
        partitions = 0 if isinstance(t, str) else int(t.get("partitions", 0) or 0)
        rf = 0 if isinstance(t, str) else int(t.get("replicationFactor", 0) or 0)
        created.append(new_kafka_topic(cfg, name, partitions, rf))
    return created


def show_kafka_topic(cfg: KafkaConfig, topic: str) -> List[str]:
    if not topic:
        raise Exception("Falta el nombre del topico (-Topic).")
    assert_kafka_running(cfg)
    res = invoke_kafka_tool(cfg, "kafka-topics", ["--bootstrap-server", cfg.bootstrap, "--describe", "--topic", topic])
    if res.exit_code != 0:
        raise Exception("No se pudo describir '{}': {}".format(topic, " ".join(select_kafka_output(res.output))))
    lines = select_kafka_output(res.output)
    for line in lines:
        print(line)
    return lines


def _remove_kafka_topic_dirs(cfg: KafkaConfig, topic: str) -> None:
    pattern = re.compile(r"^{}-\d+(\.[0-9a-f]+-delete)?$".format(re.escape(topic)))
    for directory in _get_kafka_data_dirs(cfg):
        if not os.path.isdir(directory):
            continue
        for entry in os.listdir(directory):
            full = os.path.join(directory, entry)
            if os.path.isdir(full) and pattern.match(entry):
                import shutil

                shutil.rmtree(full)
                ui.write_log("Eliminada {}".format(full))


def _repair_kafka_after_delete(cfg: KafkaConfig, topic: str) -> bool:
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline and test_tcp_port(cfg.broker_host, cfg.broker_port):
        time.sleep(0.5)
    if test_tcp_port(cfg.broker_host, cfg.broker_port):
        return False
    ui.write_log("Kafka se detuvo al borrar '{}' (limitacion de Kafka en Windows): se limpian sus carpetas y se reinicia.".format(topic), "Warn")
    stop_kafka_server(cfg)
    _remove_kafka_topic_dirs(cfg, topic)
    start_kafka_server(cfg)
    return True


def remove_kafka_topic(cfg: KafkaConfig, topic: str) -> dict:
    if not topic:
        raise Exception("Falta el nombre del topico (-Topic).")
    assert_kafka_running(cfg)
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se eliminaria '{}'".format(topic))
        return None
    res = invoke_kafka_tool(cfg, "kafka-topics", ["--bootstrap-server", cfg.bootstrap, "--delete", "--topic", topic])
    if res.exit_code != 0:
        raise Exception("No se pudo eliminar '{}': {}".format(topic, " ".join(select_kafka_output(res.output))))
    ui.write_log("Topico '{}' eliminado.".format(topic), "Ok")
    restarted = _repair_kafka_after_delete(cfg, topic)
    return {"deleted": topic, "brokerRestarted": restarted}


# ---- Producer/consumer ----

def send_kafka_message(cfg: KafkaConfig, topic: str, message: Optional[List[str]] = None, with_key: bool = False, message_file: Optional[str] = None) -> Optional[dict]:
    if not topic:
        raise Exception("Falta el nombre del topico (-Topic).")
    messages = [m for m in (message or []) if m not in (None, "")]
    if message_file:
        messages += read_value_file(message_file, "mensajes")
    assert_kafka_running(cfg)
    producer_args = ["--bootstrap-server", cfg.bootstrap, "--topic", topic]
    prop = get_kafka_property_flag(cfg, "reader")
    if with_key:
        producer_args += [prop, "parse.key=true", prop, "key.separator=:"]

    if not messages:
        start_kafka_tool_window(cfg, "Producer {}".format(topic), "kafka-console-producer", producer_args)
        ui.write_log("Producer abierto en otra ventana: escribe un mensaje por linea (Ctrl+C para salir).", "Ok")
        return None
    if runtime.dry_run:
        ui.write_log("[DRY-RUN] Se enviarian {} mensaje(s) a '{}'".format(len(messages), topic))
        return None

    c = get_kafka_java_command(cfg, "kafka-console-producer", producer_args)
    display = format_command_line(c["file_path"], c["argument_list"])
    write_command_start("Run", "{}  <<  {} mensaje(s)".format(display, len(messages)))
    start = time.monotonic()
    input_text = "\n".join(messages) + "\n"
    import subprocess

    proc = subprocess.run(
        [c["file_path"], *c["argument_list"]], input=input_text.encode("utf-8"),
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, cwd=cfg.home,
    )
    elapsed = time.monotonic() - start
    out = proc.stdout.decode("utf-8", errors="replace").splitlines() if proc.stdout else []
    write_command_end(proc.returncode == 0, elapsed, "exit {}".format(proc.returncode))
    if proc.returncode != 0:
        from devtool.core import steps
        from devtool.core.process_run import LastFailure

        steps.last_failure = LastFailure(command=display, exit_code=proc.returncode, output=out)
        raise Exception("El producer fallo: {}".format(" ".join(select_kafka_output(out))))
    ui.write_log("{} mensaje(s) enviados a '{}'.".format(len(messages), topic), "Ok")
    return {"topic": topic, "sent": len(messages)}


def _consumer_line_to_dict(line: str) -> dict:
    parts = line.split("\t")
    if len(parts) >= 4:
        m = re.match(r"^CreateTime:(\d+)$", parts[0])
        if m:
            from datetime import datetime, timezone

            ts = datetime.fromtimestamp(int(m.group(1)) / 1000, tz=timezone.utc).isoformat()
            key = None if parts[2] == "null" else parts[2]
            return {
                "timestamp": ts, "partition": parts[1].replace("Partition:", ""),
                "key": key, "value": "\t".join(parts[3:]),
            }
    return {"timestamp": None, "partition": None, "key": None, "value": line}


def receive_kafka_message(cfg: KafkaConfig, topic: str, from_beginning: bool = False, group: Optional[str] = None, max_messages: int = 0) -> Optional[List[dict]]:
    if not topic:
        raise Exception("Falta el nombre del topico (-Topic).")
    assert_kafka_running(cfg)
    prop = get_kafka_property_flag(cfg, "formatter")
    consumer_args = [
        "--bootstrap-server", cfg.bootstrap, "--topic", topic,
        prop, "print.key=true", prop, "print.partition=true", prop, "print.timestamp=true",
    ]
    if from_beginning:
        consumer_args.append("--from-beginning")
    if group:
        consumer_args += ["--group", group]

    if max_messages and max_messages > 0:
        consumer_args += ["--max-messages", str(max_messages), "--timeout-ms", "10000"]
        ui.write_log("Leyendo hasta {} mensaje(s) de '{}' (timeout 10s)".format(max_messages, topic), "Step")
        res = invoke_kafka_tool(cfg, "kafka-console-consumer", consumer_args)
        if res.exit_code != 0 and not any(l.startswith("Processed a total") for l in res.output):
            raise Exception("El consumer fallo: {}".format(" ".join(select_kafka_output(res.output)[:3])))
        lines = [l for l in select_kafka_output(res.output) if re.match(r"^(CreateTime|LogAppendTime|NO_TIMESTAMP)", l)]
        if not lines:
            ui.write_log("No llegaron mensajes.", "Warn")
        for line in lines:
            print(line)
        return [_consumer_line_to_dict(l) for l in lines]
    start_kafka_tool_window(cfg, "Consumer {}".format(topic), "kafka-console-consumer", consumer_args)
    ui.write_log("Consumer abierto en otra ventana (Ctrl+C para salir).", "Ok")
    return None
