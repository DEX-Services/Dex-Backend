# Sourced only by the positive phase of the single owned Sydney fixture.
# The operator verifies the exact official dist hashes before extraction.
compound_kafka_start() {
  [ "$(uname -s)" = Linux ] && [ "$(id -u)" -ne 0 ] || return 2
  kafka_bin=${BITDX_LAB_VERIFIED_KAFKA_BIN:?missing verified Kafka bin}
  java_home=${BITDX_LAB_VERIFIED_JAVA_HOME:?missing verified Java home}
  case $kafka_bin in /tmp/bitdx-*/kafka_2.13-4.4.0/bin) ;; *) return 2 ;; esac
  case $java_home in /tmp/bitdx-*/*) ;; *) return 2 ;; esac
  [ "$(realpath "$kafka_bin")" = "$kafka_bin" ] && [ "$(realpath "$java_home")" = "$java_home" ] && [ -x "$java_home/bin/java" ] || return 2
  scope="$work/compound-kafka"
  mkdir -m 700 "$scope"
  unset CLASSPATH JMX_PORT KAFKA_JMX_OPTS KAFKA_OPTS JAVA_TOOL_OPTIONS JDK_JAVA_OPTIONS _JAVA_OPTIONS
  JAVA_HOME=$java_home
  KAFKA_HEAP_OPTS='-Xms48m -Xmx96m'
  LOG_DIR="$scope/jvm-logs"
  export JAVA_HOME KAFKA_HEAP_OPTS LOG_DIR
  ports=$(python3 - <<'PY'
import socket
with socket.socket() as a, socket.socket() as b:
    a.bind(('127.0.0.1', 0))
    b.bind(('127.0.0.1', 0))
    print(a.getsockname()[1], b.getsockname()[1])
PY
)
  set -- $ports
  [ "$#" -eq 2 ] || return 2
  broker_port=$1 controller_port=$2
  openssl req -x509 -nodes -newkey rsa:2048 -days 1 -subj '/CN=Owned compound fixture root' \
    -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -keyout "$scope/ca.key" -out "$scope/ca.pem"
  for who in server admin producer observer; do
    openssl req -new -nodes -newkey rsa:2048 -subj "/CN=bitdx-compound-$who" \
      -keyout "$scope/$who.key.tmp" -out "$scope/$who.csr"
    {
      printf '%s\n' 'basicConstraints=critical,CA:FALSE' 'keyUsage=critical,digitalSignature,keyEncipherment'
      if [ "$who" = server ]; then
        printf '%s\n' 'extendedKeyUsage=serverAuth,clientAuth' 'subjectAltName=IP:127.0.0.1'
      else
        printf '%s\n' 'extendedKeyUsage=clientAuth'
      fi
    } >"$scope/$who.ext"
    openssl x509 -req -in "$scope/$who.csr" -CA "$scope/ca.pem" -CAkey "$scope/ca.key" -CAcreateserial \
      -days 1 -sha256 -extfile "$scope/$who.ext" -out "$scope/$who.crt" 2>>"$scope/bootstrap.log"
    openssl pkcs8 -topk8 -nocrypt -in "$scope/$who.key.tmp" -out "$scope/$who.pem"
    cat "$scope/$who.crt" "$scope/ca.pem" >>"$scope/$who.pem"
    rm -f "$scope/$who.key.tmp"
    cat >"$scope/$who.properties" <<EOF
security.protocol=SSL
ssl.keystore.type=PEM
ssl.keystore.location=$scope/$who.pem
ssl.truststore.type=PEM
ssl.truststore.location=$scope/ca.pem
ssl.endpoint.identification.algorithm=https
ssl.enabled.protocols=TLSv1.3
ssl.protocol=TLSv1.3
request.timeout.ms=3000
default.api.timeout.ms=5000
EOF
  done
  rm -f "$scope/ca.key"
  cat >>"$scope/producer.properties" <<'EOF'
acks=all
enable.idempotence=false
retries=0
max.in.flight.requests.per.connection=1
max.block.ms=5000
delivery.timeout.ms=6000
EOF
  cat >>"$scope/observer.properties" <<'EOF'
isolation.level=read_committed
enable.auto.commit=false
allow.auto.create.topics=false
EOF
  cat >>"$scope/server.properties" <<EOF
process.roles=broker,controller
node.id=1
controller.quorum.voters=1@127.0.0.1:$controller_port
listeners=TEST://127.0.0.1:$broker_port,CONTROLLER://127.0.0.1:$controller_port
advertised.listeners=TEST://127.0.0.1:$broker_port
listener.security.protocol.map=TEST:SSL,CONTROLLER:SSL
inter.broker.listener.name=TEST
controller.listener.names=CONTROLLER
ssl.client.auth=required
log.dirs=$scope/log
metadata.log.dir=$scope/metadata
auto.create.topics.enable=false
delete.topic.enable=false
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
group.initial.rebalance.delay.ms=0
num.network.threads=2
num.io.threads=4
num.replica.fetchers=1
num.partitions=1
log.cleaner.enable=false
authorizer.class.name=org.apache.kafka.metadata.authorizer.StandardAuthorizer
allow.everyone.if.no.acl.found=false
super.users=User:CN=bitdx-compound-server;User:CN=bitdx-compound-admin
EOF
  BITDX_BI2X_BATCH_KAFKA_CLUSTER=$("$kafka_bin/kafka-storage.sh" random-uuid)
  "$kafka_bin/kafka-storage.sh" format -t "$BITDX_BI2X_BATCH_KAFKA_CLUSTER" -c "$scope/server.properties" >>"$scope/bootstrap.log" 2>&1
  KAFKA_HEAP_OPTS='-Xms128m -Xmx320m' "$kafka_bin/kafka-server-start.sh" "$scope/server.properties" >"$scope/broker.log" 2>&1 &
  compound_kafka_pid=$!
  BITDX_BI2X_BATCH_KAFKA_ADDR="127.0.0.1:$broker_port"
  BITDX_BI2X_BATCH_KAFKA_BIN=$kafka_bin
  BITDX_BI2X_BATCH_KAFKA_TOPIC="bitdx-v2-execution-bi2x-compound-$(openssl rand -hex 6)"
  export BITDX_BI2X_BATCH_KAFKA_BIN BITDX_BI2X_BATCH_KAFKA_ADDR BITDX_BI2X_BATCH_KAFKA_TOPIC BITDX_BI2X_BATCH_KAFKA_CLUSTER
  localtries=0
  while ! "$kafka_bin/kafka-topics.sh" --bootstrap-server "$BITDX_BI2X_BATCH_KAFKA_ADDR" --command-config "$scope/admin.properties" --list >"$scope/topic-probe.log" 2>&1; do
    localtries=$((localtries+1))
    if [ "$localtries" -ge 7 ] || ! kill -0 "$compound_kafka_pid" 2>/dev/null; then
      tail -25 "$scope/broker.log" >&2
      return 2
    fi
    sleep 1
  done
  "$kafka_bin/kafka-topics.sh" --bootstrap-server "$BITDX_BI2X_BATCH_KAFKA_ADDR" --command-config "$scope/admin.properties" \
    --create --topic "$BITDX_BI2X_BATCH_KAFKA_TOPIC" --partitions 1 --replication-factor 1
  for side in producer observer; do
    if [ "$side" = producer ]; then op=Write; else op=Read; fi
    "$kafka_bin/kafka-acls.sh" --bootstrap-server "$BITDX_BI2X_BATCH_KAFKA_ADDR" --command-config "$scope/admin.properties" \
     --add --allow-principal "User:CN=bitdx-compound-$side" --operation "$op" --operation Describe --topic "$BITDX_BI2X_BATCH_KAFKA_TOPIC"
  done
  printf '%s\n' SYDNEY_4D_ISOLATED_KAFKA_MTLS_TOPIC_READY
}
