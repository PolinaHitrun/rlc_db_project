SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS annotation_audit (
    audit_id INT AUTO_INCREMENT PRIMARY KEY,
    ann_id INT NOT NULL,
    old_tag_code VARCHAR(30),
    new_tag_code VARCHAR(30),
    old_status VARCHAR(20),
    new_status VARCHAR(20),
    changed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_audit_ann FOREIGN KEY (ann_id) REFERENCES annotations(ann_id) ON DELETE CASCADE
) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS valid_error_tags (
    tag_code VARCHAR(30) PRIMARY KEY,
    source_group VARCHAR(30) NOT NULL DEFAULT 'merged',
    note VARCHAR(255) NOT NULL DEFAULT ''
) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

INSERT IGNORE INTO valid_error_tags (tag_code, source_group, note) VALUES
('Graph', 'both', 'Смешение алфавитов / похожих символов'),
('Hyphen', 'both', 'Ошибки в дефисном написании'),
('Space', 'both', 'Ошибки в слитно-раздельном написании'),
('Ortho', 'both', 'Прочие орфографические ошибки'),
('Typo', 'sheet', 'Опечатка'),
('Translit', 'both', 'Неверная транслитерация имени собственного'),
('Misspell', 'both', 'Комплексная орфографическая ошибка'),
('Caps', 'sheet', 'Ошибка в регистре (прописные/строчные)'),
('Deriv', 'both', 'Словотворчество / словообразовательная ошибка'),
('Infl', 'both', 'Несуществующее окончание в парадигме'),
('Num', 'both', 'Неверная числовая форма'),
('Gender', 'both', 'Изменение родовой принадлежности слова'),
('Altern', 'both', 'Ошибка в чередовании основы'),
('Morph', 'help', 'Прочие морфологические ошибки'),
('POS', 'sheet', 'Ошибка в части речи'),
('Passive', 'both', 'Неверное использование пассива'),
('Refl', 'both', 'Неверное употребление возвратных глаголов'),
('Asp', 'both', 'Ошибка в виде глагола / глаголах движения'),
('Tense', 'both', 'Ошибка во временной форме глагола'),
('Voice', 'sheet', 'Ошибка в залоге'),
('Mode', 'both', 'Ошибка в наклонении'),
('Finit', 'sheet', 'Ошибка в финитности'),
('AgrNum', 'both', 'Согласование по числу'),
('AgrCase', 'both', 'Согласование по падежу'),
('AgrGender', 'both', 'Согласование по роду'),
('AgrPers', 'both', 'Согласование по лицу'),
('Gerund', 'sheet', 'Ошибка в деепричастии'),
('AgrGerund', 'help', 'Согласование деепричастия'),
('ArgStr', 'help', 'Ошибка в аргументной структуре'),
('Gov', 'both', 'Ошибка в управлении'),
('Ref', 'both', 'Ошибка в употреблении местоимений'),
('Conj', 'both', 'Ошибка в употреблении союза'),
('WO', 'both', 'Ошибка в порядке слов'),
('Neg', 'both', 'Ошибка в отрицании'),
('GenNeg', 'help', 'Ошибка в отрицании при инфинитиве'),
('Cop', 'sheet', 'Ошибка в связке'),
('Aux', 'help', 'Неверное употребление глагола «есть» / связок'),
('Brev', 'both', 'Краткие/полные прилагательные'),
('Com', 'both', 'Сравнительные формы'),
('Impers', 'both', 'Безличные и неопределённо-личные конструкции'),
('Nominative', 'sheet', 'Ошибка в номинативе'),
('Constr', 'help', 'Ошибка в конструкции'),
('Syntax', 'both', 'Прочие синтаксические ошибки'),
('Lex', 'both', 'Неверное словоупотребление'),
('Prep', 'both', 'Ошибка в употреблении предлога'),
('CollocNP', 'sheet', 'Ошибка в коллокации (NP)'),
('Non-Idiomatic', 'sheet', 'Неидиоматичное выражение'),
('Idiom', 'both', 'Ошибка в устойчивом словосочетании'),
('Par', 'help', 'Паронимия'),
('CS', 'both', 'Code-switching'),
('Disc', 'help', 'Дискурсивная ошибка'),
('Transfer', 'both', 'Интерференция с L1'),
('Not-clear', 'both', 'Невозможно восстановить смысл'),
('Motion', 'sheet', 'Глаголы движения'),
('Miss', 'both', 'Пропуск элемента'),
('Extra', 'both', 'Лишний элемент'),
('Transp', 'help', 'Перестановка двух соседних элементов'),
('Subst', 'help', 'Замена элемента');

INSERT IGNORE INTO error_tags (tag_code, category, description, is_active)
SELECT tag_code, source_group, note, TRUE
FROM valid_error_tags;

CREATE TABLE IF NOT EXISTS corpus_stats_snapshot (
    snapshot_id INT AUTO_INCREMENT PRIMARY KEY,
    metric_group VARCHAR(32) NOT NULL,
    metric_key VARCHAR(100) NOT NULL,
    secondary_key VARCHAR(100) NOT NULL DEFAULT '',
    cnt_total BIGINT NOT NULL DEFAULT 0,
    cnt_approved BIGINT NOT NULL DEFAULT 0,
    cnt_pending BIGINT NOT NULL DEFAULT 0,
    cnt_rejected BIGINT NOT NULL DEFAULT 0,
    refreshed_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_stats_metric (metric_group, metric_key, secondary_key),
    KEY idx_stats_group (metric_group)
)CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

DELIMITER //

CREATE TRIGGER trg_annotations_before_insert_validate_tag
BEFORE INSERT ON annotations
FOR EACH ROW
BEGIN
    DECLARE v_exists INT DEFAULT 0;

    SELECT COUNT(*)
    INTO v_exists
    FROM valid_error_tags
    WHERE tag_code = NEW.tag_code;

    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Invalid error tag: tag_code is not in valid_error_tags';
    END IF;
END //

CREATE TRIGGER trg_annotations_after_update
AFTER UPDATE ON annotations
FOR EACH ROW
BEGIN
    IF (OLD.tag_code <> NEW.tag_code) OR (OLD.status <> NEW.status) THEN
        INSERT INTO annotation_audit (
            ann_id, old_tag_code, new_tag_code, old_status, new_status
        ) VALUES (
            NEW.ann_id, OLD.tag_code, NEW.tag_code, OLD.status, NEW.status
        );
    END IF;
END //

CREATE TRIGGER trg_annotations_after_insert_stats
AFTER INSERT ON annotations
FOR EACH ROW
BEGIN
    DECLARE v_cefr VARCHAR(10) DEFAULT 'N/A';

    UPDATE corpus_stats_snapshot
    SET cnt_total = cnt_total + 1,
        refreshed_at = CURRENT_TIMESTAMP
    WHERE metric_group = 'summary' AND metric_key = 'annotations';

    INSERT INTO corpus_stats_snapshot (
        metric_group, metric_key, secondary_key, cnt_total, cnt_approved, cnt_pending, cnt_rejected, refreshed_at
    )
    VALUES (
        'by_tag',
        NEW.tag_code,
        '',
        1,
        IF(NEW.status = 'approved', 1, 0),
        IF(NEW.status = 'pending', 1, 0),
        IF(NEW.status = 'rejected', 1, 0),
        CURRENT_TIMESTAMP
    )
    ON DUPLICATE KEY UPDATE
        cnt_total = cnt_total + 1,
        cnt_approved = cnt_approved + IF(NEW.status = 'approved', 1, 0),
        cnt_pending = cnt_pending + IF(NEW.status = 'pending', 1, 0),
        cnt_rejected = cnt_rejected + IF(NEW.status = 'rejected', 1, 0),
        refreshed_at = CURRENT_TIMESTAMP;

    INSERT INTO corpus_stats_snapshot (
        metric_group, metric_key, secondary_key, cnt_total, refreshed_at
    )
    SELECT 'by_annotator', ann.name, ann.role, 1, CURRENT_TIMESTAMP
    FROM annotators ann
    WHERE ann.annotator_id = NEW.annotator_id
    ON DUPLICATE KEY UPDATE
        cnt_total = cnt_total + 1,
        refreshed_at = CURRENT_TIMESTAMP;

    SELECT COALESCE(d.cefr_level, 'N/A') INTO v_cefr
    FROM sentences s
    JOIN documents d ON s.doc_id = d.doc_id
    WHERE s.sentence_id = NEW.sentence_id
    LIMIT 1;

    INSERT INTO corpus_stats_snapshot (
        metric_group, metric_key, secondary_key, cnt_total, refreshed_at
    )
    VALUES ('by_cefr', v_cefr, '', 1, CURRENT_TIMESTAMP)
    ON DUPLICATE KEY UPDATE
        cnt_total = cnt_total + 1,
        refreshed_at = CURRENT_TIMESTAMP;
END //

CREATE PROCEDURE approve_high_confidence_annotations(IN p_min_confidence DECIMAL(3, 2))
BEGIN
    UPDATE annotations
    SET status = 'approved'
    WHERE status = 'pending'
      AND confidence >= p_min_confidence;
END //

CREATE PROCEDURE refresh_corpus_stats()
BEGIN
    DELETE FROM corpus_stats_snapshot;

    INSERT INTO corpus_stats_snapshot (metric_group, metric_key, secondary_key, cnt_total)
    SELECT 'summary', 'documents', '', COUNT(*) FROM documents
    UNION ALL
    SELECT 'summary', 'sentences', '', COUNT(*) FROM sentences
    UNION ALL
    SELECT 'summary', 'annotations', '', COUNT(*) FROM annotations;

    INSERT INTO corpus_stats_snapshot (
        metric_group, metric_key, secondary_key, cnt_total, cnt_approved, cnt_pending, cnt_rejected
    )
    SELECT 'by_tag',
           tag_code,
           '',
           COUNT(*),
           COALESCE(SUM(status = 'approved'), 0),
           COALESCE(SUM(status = 'pending'), 0),
           COALESCE(SUM(status = 'rejected'), 0)
    FROM annotations
    GROUP BY tag_code
    ORDER BY COUNT(*) DESC;

    INSERT INTO corpus_stats_snapshot (metric_group, metric_key, secondary_key, cnt_total)
    SELECT 'by_annotator',
           ann.name,
           ann.role,
           COUNT(a.ann_id)
    FROM annotators ann
    LEFT JOIN annotations a ON ann.annotator_id = a.annotator_id
    GROUP BY ann.annotator_id, ann.name, ann.role
    ORDER BY COUNT(a.ann_id) DESC;

    INSERT INTO corpus_stats_snapshot (metric_group, metric_key, secondary_key, cnt_total)
    SELECT 'by_cefr',
           COALESCE(cefr_level, 'N/A'),
           '',
           COUNT(*)
    FROM documents
    GROUP BY COALESCE(cefr_level, 'N/A')
    ORDER BY COALESCE(cefr_level, 'N/A');
END //

DELIMITER ;

CALL refresh_corpus_stats();