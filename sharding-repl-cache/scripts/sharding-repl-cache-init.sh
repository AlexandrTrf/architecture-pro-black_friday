#!/bin/bash
set -e

# Функция ожидания, пока Mongo в контейнере не станет доступной
wait_mongo() {
  local container=$1
  local port=$2
  echo "⏳ Ждём, пока $container ($port) станет доступен..."
  until docker compose exec -T "$container" mongosh --port "$port" --eval "db.adminCommand('ping')" &>/dev/null; do
    sleep 2
  done
  echo "✅ $container готов."
}

echo "Ожидаем запуск контейнеров..."
sleep 10

#########################################
# 1. Ждём, пока все Mongo контейнеры станут доступны
#########################################
wait_mongo configSrv1 27017
wait_mongo configSrv2 27017
wait_mongo configSrv3 27017
wait_mongo shard1a 27018
wait_mongo shard1b 27019
wait_mongo shard1c 27020
wait_mongo shard2a 27021
wait_mongo shard2b 27022
wait_mongo shard2c 27023

#########################################
# 2. Инициализация Config Server
#########################################
echo "🚀 Инициализация Config Server 1..."
docker compose exec -T configSrv1 mongosh --port 27017 --quiet <<'EOF'
rs.initiate(
  {
  _id: "configReplSet",
  configsvr: true,
  members: [
    { _id: 0, host: "configSrv1:27017" },
    { _id: 1, host: "configSrv2:27017" },
    { _id: 2, host: "configSrv3:27017" }
  ]
  }
);
EOF
sleep 5

#########################################
# 3. Инициализация Shard1
#########################################
echo "🚀 Инициализация Shard1..."
docker compose exec -T shard1a mongosh --port 27018 --quiet <<'EOF'
rs.initiate({
  _id: "shard1",
  members: [
    { _id: 0, host: "shard1a:27018" },
    { _id: 1, host: "shard1b:27019" },
    { _id: 2, host: "shard1c:27020" }
  ]
});
EOF
sleep 5

#########################################
# 4. Инициализация Shard2
#########################################
echo "🚀 Инициализация Shard2..."
docker compose exec -T shard2a mongosh --port 27021 --quiet <<'EOF'
rs.initiate({
  _id: "shard2",
  members: [
    { _id: 0, host: "shard2a:27021" },
    { _id: 1, host: "shard2b:27022" },
    { _id: 2, host: "shard2c:27023" }
  ]
});
EOF
sleep 5

wait_mongo mongos_router 27025

#########################################
# 5. Настройка Mongos Router
#########################################
echo "⚙️ Настройка Mongos Router..."
docker compose exec -T mongos_router mongosh --port 27025 --quiet <<'EOF'
sh.addShard("shard1/shard1a:27018,shard1b:27019,shard1c:27020");
sh.addShard("shard2/shard2a:27021,shard2b:27022,shard2c:27023");
sh.enableSharding("somedb");
sh.shardCollection("somedb.helloDoc", { "name" : "hashed" } );

use somedb;
for (var i = 0; i < 1000; i++) {
  db.helloDoc.insertOne({ age: i, name: "ly" + i });
}
print("Количество документов:", db.helloDoc.countDocuments());
EOF

echo "✅ Кластер MongoDB успешно инициализирован!"

#echo "⚙️ Настройка кластера Redis"
#
#docker compose exec -T redis_1 redis-cli --cluster create \
#  redis_1:7000 \
#  redis_2:7001 \
#  redis_3:7002 \
#  redis_4:7003 \
#  redis_5:7004 \
#  redis_6:7005 \
#  --cluster-replicas 1 <<'EOF'
#yes
#EOF
#
#echo "✅ Кластер Redis успешно инициализирован!"
