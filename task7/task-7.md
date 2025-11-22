## Коллекция `orders`

### Схема

```
{
  _id: ObjectId,                    // Уникальный идентификатор заказа
  customer_id: String,            // Уникальный идентификатор клиента
  order_date: Date,                  // Дата и время оформления заказа
  items:[                           // Продукты в заказе
     product_id: String,            // Уникальный идентификатор продукта
     product_name: String,          // Название продукта
     product_category: String       // Категория товара
     quantity: Number,              // Количество в заказе
     price: Decimal128              // Цена за единицу
  ],
  order_status: String              // Статус заказа
  order_amount: Decimal128          // Итоговая цена заказа
  geodata: String                   // Геоданные
}
```

### Шард-ключ
`{ customer_id: "hashed", order_date: 1 }`
### Стратегия шардирования
Выбран compound hashed key. MongoDb позволяет в составном ключе указать лишь 1 поле как хэшированное.
В качестве хэшированного поля выбрано поле customer_id, что позволит распределить равномерно нагрузки
пользователей по шардам кластера, позволяет избежать ситуаций hot-shard. 
Наличие в шард-ключе поля order_date обеспечивает сортировку по данных по времени внутри шарда.

Такая стратегия обеспечивает быструю выборку по конкретному пользователю.
Запросы по диапазонам дат для конкретного пользователя так же будут быстрыми.

### Индексы
order_status
```javascript
db.orders.createIndex({ _id: 1, status: 1 })
db.orders.createIndex({ geozone: 1, status: 1, order_date: -1 })
db.orders.createIndex({ status: 1, updated_at: -1 })
```

## Коллекция `products`

### Схема

```
{
  _id: ObjectId,                    // Уникальный идентификатор товара
  product_name: String,            // Наименование товара
  product_category: String,        // Категория товара
  price: Decimal128,              // Цена за единицу
  stock: [                          // Остаток товара в каждой геозоне
    {
      geozone: String,              // moscow, ekaterinburg, kaliningrad, и т.д.
      quantity: Number,             // Количество на складе
      reserved: Number,             // Зарезервировано в корзинах/заказах
      last_updated: Date
    }
  ],
  attributes: {                     // Дополнительные атрибуты
    color: String,
    size: String
  }
}
```

### Шард-ключ
`{ _id: "hashed" }`
### Стратегия шардирования
Выбран hashed key.
Обеспечивает распределение по продуктам и быстрый targeted поиск - отображение карточки товара.
Для поиска по категориям, обновления остатков и фильтрации категория + цена необходимы дополнительные индексы,
поиск по категориям будет scatter-gather, но за счет индекса - быстрым.
### Индексы
```javascript
db.orders.createIndex({ product_category: 1 })
db.orders.createIndex({ product_category: 1,  price: 1 })
db.products.createIndex({ stock.geozone: 1, stock.quantity: 1 })
```
## Коллекция `carts`

### Схема

```
{
  _id: ObjectId,                    // Уникальный идентификатор корзины
  user_id: String,            // Уникальный идентификатор пользователя
  session_id: String,            // Уникальный идентификатор сессии для гостя
  items: [                           // Продукты в заказе
     product_id: String,            // Уникальный идентификатор продукта
     quantity: Number              // Количество в заказе
  ],
  status: String,                   // Статус корзины
  created_at: Date,                  // Дата создания
  updated_at: Date,                  // Дата создания
  expires_at: Date                  // Дата создания
}
```

### Шард-ключ
`{ user_id: "hashed" }`
### Стратегия шардирования
Выбран hashed key.
Обеспечивает распределение по зарегистрированным пользователям, быстрый target поиск по user_id.
Для поиска по session_id добавлен дополнительный индекс, который ускорит scatter-gather запрос.

### Индексы
```
db.carts.createIndex({ user_id: 1, status: 1 })
db.carts.createIndex({ _id: 1 })
db.carts.createIndex({ session_id: 1, status: 1 })
db.carts.createIndex({ expires_at: 1 }, { expireAfterSeconds: 0 })  // TTL индекс
```

