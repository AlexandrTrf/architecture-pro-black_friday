Набор метрик для отслеживания состояния шардов
Механизмы автоматического перераспределения данных + новый ключ шардирования
Примеры команд и настроек MongoDb

## Набор метрик для мониторинга шардов

### Метрики каждого шарда

#### Репликация: 

Репликационное отставание
replication_lag

```replSetGetStatus().members[*].optimeData```

replication_lag <=  2 секунд

Оплог: объем и временное окно
oplog_window

```serverStatus().oplog```

oplog_window  - 24-72 часа

#### WiredTiger Cache:

Использование кэша
cache_usage

```serverStatus().wiredTiger.cache```
cache_usage < 70%

#### Операции:
opcounters

```serverStatus().opcounters```

Резкое увеличение writes - свидетельство повышения нагрузки на PRIMARY 


#### Блокировки:
locks

```serverStatus().locks```

Не более 5% 

#### Latency операций:
latency

```serverStatus().opLatency```

Latency_p99_reads  99-й перцентиль времени запросов чтения

Latency_p99_writes  99-й перцентиль времени запросов записи


Latency_p99_reads < 5 ms

Latency_p99_writes < 10 ms


### Метрики шардирования кластрера

#### Распределение чанков:
chunk_distribution

Определеят эффективность шардирования и балансировки

```db.getSiblingDB("config).chunks.aggregate([{$group: {_id:"$shard", count:{$sum:1}}}])```

chunk_distribution < 20%


#### Миграции чанков:
sharding_statistics
```serverStatus().shardingStatistics```

sharding_statistics  <= 5

#### Query Targeting
sharding_statistics
Определяет правильность shard key для выбранной нагрузки

shardingStatistics:
- numSingleShard
- numMultiShard

sharding_statistics  < 5%

#### Config Server Health

Метрики:
replication_lag < 2sec
CPU < 60%
chunk metadata reads fast < 5ms
shard metadata version mismatch = 0


### Метрики запросов

#### Query Executor
metrics.queryExecutor

relation_scanned_returned  < 10

#### Slow operations

slow_ops_count

slow_ops_count  <= 10

#### Spill to Disk

spill_to_disk

spill_to_disk < 1%

## Настройка алертов

```yaml
Критические пороги:
  critical_thresholds:
    - replication_lag: > 10sec //риск потери данных
    - cache_usage: > 90% //нехватка RAM
    - oplog_window: < 1h //критическое отставание шард
    - sharding_statistics: > 20% //неверный ключ шардирования
    - dirty_pages_pct: > 40% //проблемы с записью данных
    - chunk_imbalance: >35% //неверный ключ шардирования
    - checkpoint: > 2sec //проблемы с дисковой подсистемой
    - evictions: 3000/sec // нагрузка на CPU, увеличение I/O
```

---

## Механизмы автоматического перераспределения данных

### 2.1. Стратегия смены ключа шардирования

#### Текущая проблема:

```javascript
// Неэффективный ключ шардирования - только category_id
{
    category_id: "hashed"
}
// Проблема: все товары «Электроника» попадают на один шард
```

#### Решение: Выбро другого ключа шардирования

```javascript
// Вариант 1: Хеширование составного ключа
{
    shard_key: "hashed"  // где shard_key = hash(category_id + product_id)
}

// Вариант 2: Комбинированный подход (ranged + hashed)
{
    category_id: 1,      // range-based для локальности данных
        product_id: "hashed" // hashed для равномерного распределения
}

// Вариант 3: Hashed ключ по product_id
{
  product_id: "hashed" // hashed для равномерного распределения
}
```

#### Преимущества нового ключа:

- Равномерное распределение товаров
- Предотвращение горячих шардов

### Механизм автоматической рефрагментации

```javascript
// Скрипт автоматической рефрагментации
const AutoResharding = {
    // Параметры мониторинга
    monitoring: {
        check_interval: "5m",
        metrics_window: "15m",

        hot_shard_criteria: {
            ops_threshold: 1.5,      // 150% от среднего
            cpu_threshold: 0.75,     // 75% CPU
            data_imbalance: 1.4      // 140% от среднего размера
        }
    },

    // Действия при обнаружении горячего шарда
    actions: [
        {
            name: "split_jumbo_chunks",
            trigger: "jumbo_chunks > 5",
            action: async (shard) => {
                // Принудительное разделение больших чанков
                await db.adminCommand({
                    split: "products.items",
                    bounds: [{category_id: "electronics", product_id: MinKey},
                        {category_id: "electronics", product_id: MaxKey}],
                    force: true
                });
            }
        },
        {
            name: "enable_aggressive_balancing",
            trigger: "data_imbalance_ratio > 1.5",
            action: async () => {
                // Включение агрессивной балансировки
                await db.adminCommand({
                    balancerStart: 1,
                    writeConcern: {w: "majority"}
                });

                await db.settings.update(
                    {_id: "balancer"},
                    {
                        $set: {
                            activeWindow: {start: "00:00", stop: "23:59"},
                            _secondaryThrottle: false,
                            _waitForDelete: false
                        }
                    }
                );
            }
        },
        {
            name: "refine_shard_key",
            trigger: "category_concentration > 0.6",
            action: async () => {
                // Рефайнинг ключа шардирования (MongoDB 4.4+)
                await db.adminCommand({
                    refineCollectionShardKey: "products.items",
                    key: {category_id: 1, product_id: "hashed"}
                });
            }
        }
    ]
};
```



### Пример конфигурации Prometheus для MongoDB

Скрипт python для сбора метрик
```
#!/usr/bin/env python3
from prometheus_client import start_http_server, Gauge
from pymongo import MongoClient
import time

MONGO_URI = ""

# ─────────────────────────────────────────────
# METRICS
# ─────────────────────────────────────────────
checkpoint_ms = Gauge("mongo_checkpoint_ms",
                      "WiredTiger checkpoint duration (ms)", ["shard"])
dirty_pages_pct = Gauge("mongo_dirty_pages_pct",
                        "Dirty pages in WiredTiger cache (%)", ["shard"])
evictions_rate = Gauge("mongo_evictions_sec",
                       "WiredTiger pages evicted per second", ["shard"])

repl_lag_sec = Gauge("mongo_replication_lag_sec",
                     "Replica set replication lag (sec)", ["shard", "member"])
oplog_window_hr = Gauge("mongo_oplog_window_hr",
                        "Oplog window (hours)", ["shard"])

chunk_count = Gauge("mongo_chunks",
                    "Number of chunks at shard", ["shard"])
jumbo_chunks = Gauge("mongo_jumbo_chunks",
                     "Number of jumbo chunks in shard", ["shard"])
chunk_imbalance_pct = Gauge("mongo_chunk_imbalance_pct",
                            "Chunk imbalance percentage vs best shard", ["shard"])

scatter_queries = Gauge("mongo_scatter_queries",
                        "Cluster scatter-gather queries total", ["router"])
targeted_queries = Gauge("mongo_targeted_queries",
                         "Cluster targeted queries total", ["router"])

# ─────────────────────────────────────────────
# FUNCTIONS
# ─────────────────────────────────────────────

def gather_shard_metrics(client):
    s = client.admin.command("serverStatus")

    shard_name = s["repl"]["setName"]

    # Checkpoint
    checkpoint = s["wiredTiger"]["transaction"].get(
        "transaction checkpoint most recent time (msecs)", 0)
    checkpoint_ms.labels(shard=shard_name).set(checkpoint)

    # Dirty pages
    wt = s["wiredTiger"]["cache"]
    dirty_pct = wt["tracked dirty bytes in the cache"] / wt["maximum bytes configured"] * 100
    dirty_pages_pct.labels(shard=shard_name).set(dirty_pct)

    # Evictions
    evict1 = wt["pages evicted"]
    time.sleep(1)
    s2 = client.admin.command("serverStatus")
    evict2 = s2["wiredTiger"]["cache"]["pages evicted"]
    evictions_rate.labels(shard=shard_name).set(evict2 - evict1)

def gather_replication_metrics(client):
    r = client.admin.command("replSetGetStatus")
    shard_name = r["set"]
    for m in r["members"]:
        name = m["name"]
        lag = abs(m.get("optimeDate", m.get("optime", {}).get("ts")).timestamp()
                  - r["members"][0]["optimeDate"].timestamp())
        repl_lag_sec.labels(shard=shard_name, member=name).set(lag)

def gather_oplog_window(client):
    local = client.local
    first = local.oplog.rs.find().sort("$natural", 1).limit(1)[0]["ts"]
    last = local.oplog.rs.find().sort("$natural", -1).limit(1)[0]["ts"]
    window_hr = (last.time - first.time) / 3600.0

    shard_name = client.admin.command("replSetGetStatus")["set"]
    oplog_window_hr.labels(shard=shard_name).set(window_hr)

def gather_chunk_metrics(config):
    chunks = list(config.chunks.aggregate([
        {"$group": {"_id": "$shard", "count": {"$sum": 1},
                    "jumbo": {"$sum": {"$cond": ["$jumbo", 1, 0]}}}}
    ]))

    if not chunks:
        return

    min_chunks = min(c["count"] for c in chunks)

    for c in chunks:
        shard = c["_id"]
        chunk_count.labels(shard=shard).set(c["count"])
        jumbo_chunks.labels(shard=shard).set(c["jumbo"])
        imbalance = (c["count"] - min_chunks) / min_chunks * 100 if min_chunks else 0
        chunk_imbalance_pct.labels(shard=shard).set(imbalance)

def gather_mongos_metrics(mongos):
    s = mongos.admin.command("serverStatus")
    router = s["host"]

    sh = s.get("shardingStatistics", {})
    scatter = sh.get("numMultiShard", 0)
    targeted = sh.get("numSingleShard", 0)

    scatter_queries.labels(router=router).set(scatter)
    targeted_queries.labels(router=router).set(targeted)

# ─────────────────────────────────────────────
# MAIN LOOP
# ─────────────────────────────────────────────
if __name__ == "__main__":
    start_http_server(9101)
    print("Mongo Shard Prometheus Exporter running on :9101")

    client = MongoClient(MONGO_URI)
    config = client.config

    while True:
        try:
            gather_shard_metrics(client)
            gather_replication_metrics(client)
            gather_oplog_window(client)
            gather_chunk_metrics(config)
        except Exception as e:
            print("ERROR:", e)

        time.sleep(5)

```


### Дашборд Grafana для мониторинга шардов

```json
{
  "title": "MongoDB Shard Health",
  "schemaVersion": 36,
  "version": 1,
  "panels": [
    {
      "type": "graph",
      "title": "Checkpoint Time (ms)",
      "targets": [
        {"expr": "mongo_checkpoint_ms", "legendFormat": "{{shard}}"}
      ]
    },
    {
      "type": "graph",
      "title": "Dirty Pages (%)",
      "targets": [
        {"expr": "mongo_dirty_pages_pct", "legendFormat": "{{shard}}"}
      ]
    },
    {
      "type": "graph",
      "title": "Evictions per second",
      "targets": [
        {"expr": "mongo_evictions_sec", "legendFormat": "{{shard}}"}
      ]
    },
    {
      "type": "graph",
      "title": "Replication Lag (sec)",
      "targets": [
        {"expr": "mongo_replication_lag_sec", "legendFormat": "{{shard}} - {{member}}"}
      ]
    },
    {
      "type": "graph",
      "title": "Oplog Window (hours)",
      "targets": [
        {"expr": "mongo_oplog_window_hr", "legendFormat": "{{shard}}"}
      ]
    },
    {
      "type": "graph",
      "title": "Chunk Imbalance (%)",
      "targets": [
        {"expr": "mongo_chunk_imbalance_pct", "legendFormat": "{{shard}}"}
      ]
    },
    {
      "type": "graph",
      "title": "Jumbo Chunks",
      "targets": [
        {"expr": "mongo_jumbo_chunks", "legendFormat": "{{shard}}"}
      ]
    },
    {
      "type": "graph",
      "title": "Scatter vs Targeted Queries",
      "targets": [
        {"expr": "mongo_scatter_queries", "legendFormat": "Scatter {{router}}"},
        {"expr": "mongo_targeted_queries", "legendFormat": "Targeted {{router}}"}
      ]
    }
  ]
}
```



## В итоге

Реализация предложенной стратегии позволит:

1. **Предотвратить появление горячих шардов** за счет композитного ключа шардирования и зонирования
2. **Быстро выявлять проблемы** благодаря комплексной системе мониторинга
3. **Автоматически реагировать** на дисбаланс через механизмы рефрагментации и балансировки
