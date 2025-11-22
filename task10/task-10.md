# Миграция на Cassandra: модель данных, стратегии репликации и шардирования

## Список коллекций, которые следует перенести в Cassandra

| Коллекция                                                                              | Partition Key              | Обоснование выбора PK                                                                                           | Clustering Key              | Обоснование выбора CK                                                                            | Равномерность распределения                                                                                | Решардинг                                                                                   |
|----------------------------------------------------------------------------------------|----------------------------|-----------------------------------------------------------------------------------------------------------------|-----------------------------|--------------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------|---------------------------------------------------------------------------------------------|
| **carts**<br/> частые изменения, быстрое чтение, TTL                                   | `user_id` или `session_id` | Доступ к корзине всегда через пользователя/сессию; минимальная конкуренция; естественная независимость партиций | `updated_at DESC`           | Быстрый доступ к последней версии корзины; поддержка time-ordering                               | Большое количество уникальных пользователей → равномерные хеши; отсутствие централизованных точек нагрузки | Мелкие партиции, одинакового размера; перенос при ребалансировке минимален                  |
| **orders** <br/>очень частые записи<br/>чтение по orderId                              | `(geo_zone, order_day)`    | Разделение заказов по зонам и по дням → устраняет горячие партиции; заказы равномерно разбиваются по дате       | `order_id` (или timestamp)  | Уникальный ID обеспечивает эффективное вставление; упорядочивание внутри дня                     | Данные распределяются по регионам и датам; нет централизации трафика на одну партицию                      | Разбиение по дням обеспечивает короткие партиции → ребалансировка переносит небольшие блоки |
| **order_history**<br/>чтение по ключу пользователя                                     | `user_id`                  | Историю читают только по пользователю; идеально для wide-row модели                                             | `order_ts DESC`             | Позволяет доставать последние заказы пользователя быстро и без сканирования                      | Каждый пользователь → отдельная партиция; миллионы пользователей дают естественное распределение           | Партиции фиксированного размера (история по одному user_id); перемещать легко               |
| **inventory**<br/>расчет остатков, <br/>нельзя ошибиться и продать остутствующий товар | `(geo_zone, product_id)`   | Остатки привязаны к региону; запись/чтение всегда по региону и товару → 100% оптимальный ключ                   | (нет CK) или `warehouse_id` | Обычно на комбинацию region-product хранится одна строка; CK нужен только для нескольких складов | Миллионы пар комбинаций region-product дают идеальное равномерное распределение                            | Строки маленькие, независимые; решардинг переносит минимум данных                           |
| **sessions**<br/>временные данные с коротким временем жизни, TTL                       | `session_id`               | Каждая сессия — независимый элемент; session_id даёт идеальную случайность (равномерный хеш)                    | `updated_at`                | Позволяет получать последнюю активность; TTL обеспечивает автоочистку                            | session_id → высокоэнтропийный ключ → отличное распределение; нет hotspots                                 | Малые TTL-строки, короткий срок жизни → влияние решардинга минимально                       |

## Список коллекций, который следует оставить в MongoDb

| Коллекция | Причины оставить в MongoDB |
|-----------|----------------------------|
| **products (каталог товаров)** | • Сложная структура документов с множеством атрибутов (цвет, размер, описание)<br>• Частые фильтры по категориям и диапазонам цен<br>• Полнотекстовый поиск и агрегации<br>• Cassandra неэффективна для ad-hoc запросов и фильтров |
| **users (данные пользователей)** | • Требуется транзакционная целостность при изменении профиля<br>• Частые сложные запросы по множеству полей<br>• MongoDB/SQL лучше для ACID-операций |
| **analytics / logs (подробная аналитика, события)** | • Требуются сложные агрегации и фильтры по времени/типу события<br>• MongoDB поддерживает гибкие запросы и индексацию для OLAP-подобных сценариев |
| **payments / финальные транзакции** | • Критически важная консистентность, ACID<br>• Cassandra не обеспечивает строгую транзакционность без LWT (медленно) |

## Создание таблиц


#### Carts

```sql
CREATE TABLE carts_by_user (
    user_id       UUID,
    session_id    UUID,
    updated_at    timestamp,
    cart_id       UUID,
    status        text,
    items         frozen<map<uuid, int>>, -- product_id -> quantity
    created_at    timestamp,
    expires_at    timestamp,
    PRIMARY KEY (user_id, updated_at)
) WITH CLUSTERING ORDER BY (updated_at DESC)
  AND default_time_to_live = 86400;  -- TTL: 24 часа
```

#### Orders

```sql
CREATE TABLE orders_by_id (
    order_id      UUID,
    user_id       UUID,
    geo_zone      text,
    items         frozen<map<uuid, int>>, -- product_id -> quantity
    total         decimal,
    status        text,
    created_at    timestamp,
    PRIMARY KEY (order_id)
);

-- Поток заказов по дням и регионам для write-optimization
CREATE TABLE orders_stream (
    geo_zone      text,
    order_day     text,        -- формат YYYYMMDD
    bucket_id     int,         -- hash(order_id) % N
    created_at    timestamp,
    order_id      UUID,
    user_id       UUID,
    total         decimal,
    PRIMARY KEY ((geo_zone, order_day, bucket_id), created_at, order_id)
) WITH CLUSTERING ORDER BY (created_at DESC);
```

```sql
CREATE TABLE orders_by_user (
    user_id      UUID,
    month_bucket text,       -- формат YYYY_MM
    created_at   timestamp,
    order_id     UUID,
    total        decimal,
    status       text,
    PRIMARY KEY ((user_id, month_bucket), created_at, order_id)
) WITH CLUSTERING ORDER BY (created_at DESC);
```

#### Inventory


```sql
CREATE TABLE inventory_by_product_geo (
    product_id    UUID,
    geo_zone      text,
    available_qty int,
    reserved_qty  int,
    warehouse_id  text,
    updated_at    timestamp,
    PRIMARY KEY ((product_id, geo_zone), warehouse_id)
);
```

#### Sessions

```sql
CREATE TABLE sessions (
    session_id   UUID,
    user_id      UUID,
    data         text,
    created_at   timestamp,
    updated_at   timestamp,
    expires_at   timestamp,
    PRIMARY KEY (session_id)
) WITH default_time_to_live = 3600;  -- TTL: 1 час
```


## Стратегии обеспечения целостности данных


| Коллекция | Рекомендуемая стратегия | Обоснование |
|-----------|------------------------|-------------|
| **carts** | Hinted Handoff + Read Repair | Корзина активно обновляется, данные ephemeral; Hinted Handoff обеспечивает быструю репликацию пропущенных записей, Read Repair исправляет редкие расхождения при чтении. |
| **orders** | Read Repair + Anti-Entropy Repair | Заказы immutable; критична целостность; Read Repair корректирует несогласованности при чтении, Anti-Entropy Repair периодически синхронизирует реплики для долговременной целостности. |
| **order_history** | Read Repair | История append-only; редкие рассинхронизации устраняются при чтении без необходимости немедленной репликации. |
| **inventory** | Hinted Handoff + Anti-Entropy Repair | Высококонкурентные остатки; Hinted Handoff быстро доставляет пропущенные записи, Anti-Entropy Repair синхронизирует остатки между репликами, предотвращая рассинхронизацию при пиковых нагрузках. |
| **sessions** | Hinted Handoff | Эфемерные данные, TTL; eventual consistency достаточно, Hinted Handoff обеспечивает доставку пропущенных записей без нагрузки на систему. |

