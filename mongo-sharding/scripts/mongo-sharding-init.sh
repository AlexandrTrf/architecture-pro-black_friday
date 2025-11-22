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
wait_mongo configSrv 27017
wait_mongo shard1 27018
wait_mongo shard2 27019

#########################################
# 2. Инициализация Config Server
#########################################
echo "🚀 Инициализация Config Server..."
docker compose exec -T configSrv mongosh --port 27017 --quiet <<'EOF'
rs.initiate(
  {
    _id : "config_server",
    configsvr: true,
    members: [
      { _id : 0, host : "configSrv:27017" }
    ]
  }
);
EOF
sleep 5

#########################################
# 3. Инициализация Shard1
#########################################
echo "🚀 Инициализация Shard1..."
docker compose exec -T shard1 mongosh --port 27018 --quiet <<'EOF'
rs.initiate(
  {
    _id : "shard1",
    members: [
      { _id : 0, host : "shard1:27018" }
    ]
  }
);
EOF
sleep 5

#########################################
# 4. Инициализация Shard2
#########################################
echo "🚀 Инициализация Shard2..."
docker compose exec -T shard2 mongosh --port 27019 --quiet <<'EOF'
rs.initiate(
  {
    _id : "shard2",
    members: [
      { _id : 0, host : "shard2:27019" }
    ]
  }
);
EOF
sleep 5

wait_mongo mongos_router 27020

#########################################
# 5. Настройка Mongos Router
#########################################
echo "⚙️ Настройка Mongos Router..."
docker compose exec -T mongos_router mongosh --port 27020 --quiet <<'EOF'
sh.addShard("shard1/shard1:27018");
sh.addShard("shard2/shard2:27019");
sh.enableSharding("somedb");
sh.shardCollection("somedb.helloDoc", { "name" : "hashed" } );

use somedb;
for (var i = 0; i < 1000; i++) {
  db.helloDoc.insertOne({ age: i, name: "ly" + i });
}
print("Количество документов:", db.helloDoc.countDocuments());
EOF

echo "✅ Кластер MongoDB успешно инициализирован!"
