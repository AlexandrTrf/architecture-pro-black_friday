## Как запустить

Запускаем docker compose

```shell
docker compose up -d
```

Конфигурируем элементы mongoDb и заполняем данными

```shell
./scripts/mongo-sharding-init.sh
```

## Как проверить

### Если вы запускаете проект на локальной машине

Откройте в браузере http://localhost:8080

Список доступных эндпоинтов, swagger http://localhost:8080/docs