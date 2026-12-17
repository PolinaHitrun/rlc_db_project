CREATE TABLE documents (
    doc_id INT AUTO_INCREMENT PRIMARY KEY,
    title VARCHAR(255) NOT NULL,
    native_lang VARCHAR(10) NOT NULL,
    cefr_level VARCHAR(2),
    genre VARCHAR(50) DEFAULT 'essay',
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_cefr CHECK (cefr_level IS NULL OR cefr_level IN ('A1', 'A2', 'B1', 'B2', 'C1', 'C2'))
) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE sentences (
    sentence_id INT AUTO_INCREMENT PRIMARY KEY,
    doc_id INT NOT NULL,
    CONSTRAINT fk_sentences_doc FOREIGN KEY (doc_id) REFERENCES documents(doc_id) ON DELETE CASCADE,
    sent_index INT NOT NULL,
    CONSTRAINT chk_sent_index CHECK (sent_index > 0),
    CONSTRAINT uq_doc_sent UNIQUE (doc_id, sent_index),
    raw_text TEXT NOT NULL,
    corrected_text TEXT
) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE error_tags (
    tag_code VARCHAR(30) PRIMARY KEY,
    category VARCHAR(50) NOT NULL,
    description TEXT NOT NULL,
    is_active BOOLEAN DEFAULT TRUE
) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE annotators (
    annotator_id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(100) NOT NULL UNIQUE,
    role VARCHAR(20) NOT NULL,
    CONSTRAINT chk_role CHECK (role IN ('human', 'model'))
) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE TABLE annotations (
    ann_id INT AUTO_INCREMENT PRIMARY KEY,
    sentence_id INT NOT NULL,
    CONSTRAINT fk_ann_sent FOREIGN KEY (sentence_id) REFERENCES sentences(sentence_id) ON DELETE CASCADE,
    annotator_id INT NOT NULL,
    CONSTRAINT fk_ann_annotator FOREIGN KEY (annotator_id) REFERENCES annotators(annotator_id) ON DELETE RESTRICT,
    tag_code VARCHAR(30) NOT NULL,
    CONSTRAINT fk_ann_tag FOREIGN KEY (tag_code) REFERENCES error_tags(tag_code) ON DELETE RESTRICT,
    quote TEXT NOT NULL,
    correction TEXT NOT NULL,
    confidence DECIMAL(3, 2) DEFAULT 1.00,
    CONSTRAINT chk_confidence CHECK (confidence BETWEEN 0.00 AND 1.00),
    status VARCHAR(20) DEFAULT 'pending',
    CONSTRAINT chk_status CHECK (status IN ('pending', 'approved', 'rejected')),
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    CONSTRAINT uq_ann_item UNIQUE (sentence_id, annotator_id, tag_code, quote(255))
) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

CREATE INDEX idx_documents_native_lang ON documents(native_lang);
CREATE INDEX idx_annotations_tag_code ON annotations(tag_code);