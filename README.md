# RLC Annotation DB Project (MySQL + FastAPI)

Учебный проект по курсу «Базы данных» (ФиКЛ) на базе аннотированного корпуса **Russian Learner Corpus** (`Russian-Learner-Corpus/rlc-annotated`). Проект реализован на **MySQL 8.4**, **FastAPI** и простом веб-интерфейсе на HTML/CSS/JS, упакованных в **Docker Compose**.

## Структура проекта

```text
rlc-db-project/
├── docker-compose.yml
├── README.md
├── db/
│   ├── init_schema.sql      # Таблицы, внешние ключи, CHECK/UNIQUE-ограничения, индексы
│   └── logic.sql            # Таблица аудита, полнотекстовый индекс, триггеры, процедуры
├── sql/
│   ├── queries.sql             # Запросы и оконная функция
│   └── transactions.sql        # Транзакции и конкурентный сценарий
└── app/
    ├── Dockerfile
    ├── requirements.txt
    ├── main.py                 # REST API и раздача статики
    ├── load_rlc.py             # Загрузка данных из репозитория rlc-annotated через requests
    └── static/
        ├── index.html
        ├── style.css
        ├── stats.html
        ├── stats.js
        └── search.js

```

## Запуск
1. Запустите контейнеры MySQL и API:

```bash
docker compose up --build -d
```

2. Загрузите данные из репозиториев (например, первые 50 документов; для загрузки всех документов передайте `--limit-docs 0`):

```bash
docker compose exec api python load_rlc.py --limit-docs 50
```
Веб-интерфейс: http://localhost:8000/

Интерактивная документация API: http://localhost:8000/docs

## Основные эндпоинты API
`GET /meta` – списки тегов ошибок, разметчиков и языков.
`GET /sentences` – список предложений с фильтрацией по родному языку, набору тегов и поиску по подстроке.
`GET /sentences/{sentence_id}/annotations` – предложение и связанные с ним аннотации.
`POST /annotations` – добавление новой аннотации с валидацией входных данных и обработкой ошибок целостности.
`PATCH /annotations/{ann_id}/status` – обновление статуса аннотации с записью в annotation_audit через триггер.
`DELETE /annotations/{ann_id}` – удаление аннотации.
`GET /annotators/{annotator_id}/annotations` – список аннотаций конкретного разметчика (с опциональной фильтрацией по статусу).
`POST /procedures/auto-approve` – вызов процедуры approve_high_confidence_annotations.
`GET /stats` – сводка по корпусу, статистика по тегам, разметчикам, уровням CEFR.
`POST /stats/refresh` – принудительный пересчёт витрины статистики через процедуру refresh_corpus_stats
`GET /audit` – отдаёт логи журнала изменений аннотаций.

## Архитектура базы данных SQL

![Схема БД](rlc_db.png)

## Триггеры
`trg_annotations_before_insert_validate_tag` – проверяет наличие тега у новой аннотации в таблице валидных тегов. Если тег отсутствует, вставка прерывается.

`trg_annotations_after_update` – после изменения тега или статуса аннотации записывает старые и новые значения в таблицу лога изменений.

`trg_annotations_after_insert_stats` – инкрементально пересчитывает статистику при добавлении или изменении аннотации.

## Процедуры

`approve_high_confidence_annotations(p_min_confidence)` – переводит аннотации со статусом `pending` и `confidence >= p_min_confidence` в статус `approved`.

`refresh_corpus_stats()` – полностью очищает статистику и пересобирает её напрямую из таблиц корпуса.