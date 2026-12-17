SET NAMES utf8mb4;

-- Пояснение уровня изоляции:
-- В MySQL InnoDB по умолчанию используется уровень изоляции REPEATABLE READ.
-- Он защищает от грязного чтения и неповторяемого чтения
-- за счёт snapshot isolation внутри транзакции, а также блокирует изменяемые строки
-- до COMMIT/ROLLBACK, предотвращая конфликтную перезапись при конкурентных обновлениях.

-- Сценарий из нескольких связанных изменений с ROLLBACK при ошибке:
-- Первая вставка корректна, но вторая нарушает валидацию тега (триггер выбрасывает 45000 / 1644).
-- Вся транзакция откатывается через ROLLBACK, поэтому первая строка в БД не остаётся.
START TRANSACTION;

INSERT INTO annotations (sentence_id, annotator_id, tag_code, quote, correction, confidence, status)
VALUES (1, 1, 'AgrCase', 'тест_корректный', 'тест_исправленный', 0.90, 'pending');

INSERT INTO annotations (sentence_id, annotator_id, tag_code, quote, correction, confidence, status)
VALUES (1, 1, 'NON_EXISTENT_TAG', 'тест_ошибка', 'тест', 0.90, 'pending');

ROLLBACK;

-- Сценарий штатного выполнения транзакции с COMMIT и вызовом процедуры:
-- Переводит pending-аннотации с confidence >= 0.95 в статус approved
-- изменение статуса фиксируется в annotation_audit через триггер trg_annotations_after_update.
START TRANSACTION;

CALL approve_high_confidence_annotations(0.95);

COMMIT;

-- Конкурентный сценарий с двумя соединениями (Session A и Session B):
-- Предположим, что аннотация с ann_id = 1 имеет статус 'pending'.

-- [Session A]
-- SET SESSION TRANSACTION ISOLATION LEVEL REPEATABLE READ;
-- START TRANSACTION;
-- UPDATE annotations SET status = 'approved' WHERE ann_id = 1;
-- Session A ещё не выполнила COMMIT; строка ann_id = 1 заблокирована для записи.

-- [Session B]
-- SET SESSION TRANSACTION ISOLATION LEVEL REPEATABLE READ;
-- START TRANSACTION;
-- Чтение до COMMIT сессии A: при REPEATABLE READ сессия B видит старый снимок данных ('pending').
-- SELECT ann_id, status FROM annotations WHERE ann_id = 1;
-- Попытка обновить ту же строку встанет в ожидание блокировки, пока Session A не завершит транзакцию:
-- UPDATE annotations SET status = 'rejected' WHERE ann_id = 1;

-- [Session A]
-- COMMIT; -- освобождает блокировку на строке ann_id = 1; в annotation_audit записан переход pending -> approved.

-- [Session B]
-- После COMMIT сессии A запрос UPDATE в Session B разблокируется и выполнится поверх обновлённой строки.
-- Затем Session B делает COMMIT или ROLLBACK:
-- COMMIT;