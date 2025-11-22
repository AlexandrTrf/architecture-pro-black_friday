## Как запустить

Переходим в каталог `sharding-repl-cache`
```shell
cd ./sharding-repl-cache
```

Запускаем docker compose

```shell
docker compose up -d
```

Конфигурируем элементы mongoDb и заполняем данными

```shell
./scripts/sharding-repl-cache-init.sh
```

## Как проверить

Откройте в браузере http://localhost:8080

Список доступных эндпоинтов, swagger http://localhost:8080/docs