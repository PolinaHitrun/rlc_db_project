SET NAMES utf8mb4;

-- выбирает предложения с ошибками для носителей указанного родного языка
SELECT d.native_lang, d.cefr_level, s.raw_text, a.tag_code, a.quote, a.correction
FROM documents d, sentences s, annotations a
WHERE d.doc_id = s.doc_id
  AND s.sentence_id = a.sentence_id
  AND d.native_lang = 'eng';

-- находит документы, в которых число аннотаций выше среднего по всем документам с разметкой
SELECT doc_id, title, native_lang
FROM documents
WHERE doc_id IN (
    SELECT s.doc_id
    FROM sentences s
    JOIN annotations a ON s.sentence_id = a.sentence_id
    GROUP BY s.doc_id
    HAVING COUNT(a.ann_id) > (
        SELECT AVG(cnt)
        FROM (
            SELECT COUNT(a2.ann_id) AS cnt
            FROM sentences s2
            JOIN annotations a2 ON s2.sentence_id = a2.sentence_id
            GROUP BY s2.doc_id
        ) sub_avg
    )
);

-- считает аннотации отдельно для моделей и людей и выводит сводку по тегам
WITH model_stats AS (
    SELECT a.tag_code, COUNT(*) AS model_cnt
    FROM annotations a
    JOIN annotators ann ON a.annotator_id = ann.annotator_id
    WHERE ann.role = 'model'
    GROUP BY a.tag_code
),
human_stats AS (
    SELECT a.tag_code, COUNT(*) AS human_cnt
    FROM annotations a
    JOIN annotators ann ON a.annotator_id = ann.annotator_id
    WHERE ann.role = 'human'
    GROUP BY a.tag_code
)
SELECT t.tag_code,
       COALESCE(m.model_cnt, 0) AS model_annotations,
       COALESCE(h.human_cnt, 0) AS human_annotations
FROM error_tags t
LEFT JOIN model_stats m ON t.tag_code = m.tag_code
LEFT JOIN human_stats h ON t.tag_code = h.tag_code
ORDER BY (COALESCE(m.model_cnt, 0) + COALESCE(h.human_cnt, 0)) DESC;

-- выводит список аннотаций с информацией о предложении, теге и разметчике
SELECT a.ann_id, s.sentence_id, s.raw_text, a.quote, a.correction,
       t.category, a.tag_code, ann.name AS annotator_name, ann.role
FROM annotations a
JOIN sentences s ON a.sentence_id = s.sentence_id
JOIN error_tags t ON a.tag_code = t.tag_code
JOIN annotators ann ON a.annotator_id = ann.annotator_id
LIMIT 50;

-- находит теги из справочника, которые ни разу не использовались в аннотациях
SELECT t.tag_code, t.category, t.description
FROM error_tags t
LEFT JOIN annotations a ON t.tag_code = a.tag_code
WHERE a.ann_id IS NULL;

-- подсчитывает количество аннотаций по каждому тегу и сортирует по убыванию
SELECT tag_code, COUNT(*) AS total_annotations
FROM annotations
GROUP BY tag_code
ORDER BY total_annotations DESC;

-- считает общее число ошибок, среднюю уверенность и долю подтверждённых по каждому тегу
SELECT tag_code,
       COUNT(*) AS total_cnt,
       ROUND(AVG(confidence), 3) AS avg_confidence,
       ROUND(AVG(CASE WHEN status = 'approved' THEN 1.0 ELSE 0.0 END), 3) AS approved_share
FROM annotations
GROUP BY tag_code
ORDER BY total_cnt DESC;

-- выбирает теги с количеством ошибок больше среднего числа ошибок на тег
SELECT tag_code, COUNT(*) AS tag_cnt
FROM annotations
GROUP BY tag_code
HAVING COUNT(*) > (
    SELECT AVG(cnt)
    FROM (
        SELECT COUNT(*) AS cnt
        FROM annotations
        GROUP BY tag_code
    ) avg_per_tag
);

-- отбирает комбинации родного языка, уровня и тега с не менее чем 5 аннотациями
SELECT d.native_lang, d.cefr_level, a.tag_code, COUNT(*) AS err_count
FROM documents d
JOIN sentences s ON d.doc_id = s.doc_id
JOIN annotations a ON s.sentence_id = a.sentence_id
GROUP BY d.native_lang, d.cefr_level, a.tag_code
HAVING COUNT(*) >= 5
ORDER BY err_count DESC;

-- ранжирует теги ошибок по частоте внутри каждого уровня владения языком
SELECT cefr_level,
       tag_code,
       err_count,
       DENSE_RANK() OVER (PARTITION BY cefr_level ORDER BY err_count DESC) AS rank_in_level
FROM (
    SELECT COALESCE(d.cefr_level, 'UNKNOWN') AS cefr_level,
           a.tag_code,
           COUNT(*) AS err_count
    FROM documents d
    JOIN sentences s ON d.doc_id = s.doc_id
    JOIN annotations a ON s.sentence_id = a.sentence_id
    GROUP BY COALESCE(d.cefr_level, 'UNKNOWN'), a.tag_code
) t
ORDER BY cefr_level, rank_in_level, tag_code;