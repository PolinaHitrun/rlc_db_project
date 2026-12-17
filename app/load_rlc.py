import argparse
import csv
import io
import json
import os
import pymysql
import requests

RLC_BASE_URL = "https://raw.githubusercontent.com/Russian-Learner-Corpus/rlc-annotated/main"
CLAUDE_CSV_URL = "https://raw.githubusercontent.com/VeraMonina/Claude_test_RLC/main/sentences_claude_annotated_final.csv"


def get_conn():
    return pymysql.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=int(os.getenv("DB_PORT", "3306")),
        user=os.getenv("DB_USER", "rlc_user"),
        password=os.getenv("DB_PASSWORD", "rlc_password"),
        database=os.getenv("DB_NAME", "rlc_db"),
        charset="utf8mb4",
        autocommit=False,
    )


def fetch_csv(url: str) -> list[dict[str, str]]:
    resp = requests.get(url, timeout=30)
    resp.raise_for_status()
    return list(csv.DictReader(io.StringIO(resp.text)))


def parse_claude_annotations(row: dict[str, str]) -> list[tuple[str, str, str]]:
    tag_raw = (row.get("tag") or "").strip()
    span = (row.get("quote") or "").strip()
    corr = (row.get("correction") or "").strip()

    if tag_raw.startswith("[") or tag_raw.startswith("{"):
        try:
            parsed = json.loads(tag_raw)
            items = parsed if isinstance(parsed, list) else [parsed]
            out = []
            for item in items:
                if isinstance(item, dict):
                    t = str(item.get("tag") or "ClaudeErr").strip()[:30]
                    s = str(item.get("quote") or span).strip()
                    c = str(item.get("correction") or corr).strip()
                    if s:
                        out.append((t or "ClaudeErr", s, c))
            if out:
                return out
        except json.JSONDecodeError:
            pass

    if span:
        return [((tag_raw or "ClaudeErr")[:30], span, corr)]
    return []


def insert_annotation_safe(cur, params: tuple) -> tuple[int, bool]:
    try:
        cur.execute(
            """
            INSERT IGNORE INTO annotations
                (sentence_id, annotator_id, tag_code, quote, correction, confidence, status)
            VALUES (%s, %s, %s, %s, %s, %s, %s);
            """,
            params,
        )
        return cur.rowcount, False
    except pymysql.err.OperationalError as e:
        if e.args and e.args[0] == 1644:
            return 0, True
        raise


def run_import(limit_docs: int | None = 50, include_claude: bool = True, step: int = 1000) -> None:
    docs = fetch_csv(f"{RLC_BASE_URL}/documents.csv")
    sents = fetch_csv(f"{RLC_BASE_URL}/sentences.csv")
    anns = fetch_csv(f"{RLC_BASE_URL}/annotations.csv")
    claude_rows = fetch_csv(CLAUDE_CSV_URL) if include_claude else []

    if limit_docs is not None and limit_docs > 0:
        docs = docs[:limit_docs]

    allowed_doc_ext_ids = {r["id"] for r in docs if r.get("id")}
    filtered_sents = [r for r in sents if r.get("document_id") in allowed_doc_ext_ids]
    allowed_sent_ext_ids = {r["id"] for r in filtered_sents if r.get("id")}
    filtered_anns = [r for r in anns if r.get("sentence_id") in allowed_sent_ext_ids]

    doc_id_map: dict[str, int] = {}
    sent_id_map: dict[str, int] = {}
    doc_sent_to_pk: dict[tuple[int, int], int] = {}
    text_to_sent_id: dict[str, int] = {}
    annotator_id_map: dict[str, int] = {}
    annotator_role_map: dict[int, str] = {}

    inserted_anns = 0
    skipped_rlc_invalid = 0
    inserted_claude = 0
    skipped_claude_invalid = 0

    total_docs = len(docs)
    total_sents = len(filtered_sents)
    total_anns = len(filtered_anns)
    total_claude = len(claude_rows)

    with get_conn() as conn:
        with conn.cursor() as cur:
            for i, r in enumerate(docs, start=1):
                title = f"{r.get('subcorpus', 'rlc')}_{r['id']} ({r.get('language_background', '')})"
                native_lang = (r.get("native") or "unk")[:10]
                cefr = r.get("level") if r.get("level") in {"A1", "A2", "B1", "B2", "C1", "C2"} else None
                genre = (r.get("subcorpus") or "essay")[:50]
                cur.execute(
                    "INSERT INTO documents (title, native_lang, cefr_level, genre) VALUES (%s, %s, %s, %s);",
                    (title, native_lang, cefr, genre),
                )
                doc_id_map[r["id"]] = cur.lastrowid
                if i % step == 0 or i == total_docs:
                    print(f"[docs] done {i}/{total_docs}, left {total_docs - i}", flush=True)

            for i, r in enumerate(filtered_sents, start=1):
                doc_pk = doc_id_map.get(r["document_id"])
                if not doc_pk:
                    continue
                try:
                    sent_idx = max(1, int(r.get("sentence_index") or 1))
                except ValueError:
                    sent_idx = 1
                raw_text = r.get("text") or ""
                corrected = r.get("corrected") or None
                cur.execute(
                    """
                    INSERT INTO sentences (doc_id, sent_index, raw_text, corrected_text)
                    VALUES (%s, %s, %s, %s)
                    ON DUPLICATE KEY UPDATE sentence_id = LAST_INSERT_ID(sentence_id);
                    """,
                    (doc_pk, sent_idx, raw_text, corrected),
                )
                sent_pk = cur.lastrowid
                sent_id_map[r["id"]] = sent_pk
                doc_sent_to_pk[(doc_pk, sent_idx)] = sent_pk
                if raw_text.strip():
                    text_to_sent_id.setdefault(raw_text.strip(), sent_pk)
                if i % step == 0 or i == total_sents:
                    print(f"[sents] done {i}/{total_sents}, left {total_sents - i}", flush=True)

            sources = sorted({(r.get("annotation_source") or "manual").strip() for r in filtered_anns})
            for src in sources:
                role = "model" if "errant" in src.lower() or "model" in src.lower() else "human"
                name = f"rlc_{src}"[:100]
                cur.execute(
                    """
                    INSERT INTO annotators (name, role)
                    VALUES (%s, %s)
                    ON DUPLICATE KEY UPDATE annotator_id = LAST_INSERT_ID(annotator_id);
                    """,
                    (name, role),
                )
                ann_pk = cur.lastrowid
                annotator_id_map[src] = ann_pk
                annotator_role_map[ann_pk] = role

            for i, r in enumerate(filtered_anns, start=1):
                sent_pk = sent_id_map.get(r["sentence_id"])
                tag = (r.get("tag") or "").strip()[:30]
                span = (r.get("quote") or "").strip()
                corr = (r.get("correction") or "").strip()
                src = (r.get("annotation_source") or "manual").strip()
                ann_pk = annotator_id_map.get(src)
                if not (sent_pk and tag and span and ann_pk):
                    continue
                role = annotator_role_map[ann_pk]
                status = "approved" if role == "human" else "pending"
                added, is_invalid = insert_annotation_safe(
                    cur,
                    (sent_pk, ann_pk, tag, span, corr, 1.00 if role == "human" else 0.85, status),
                )
                inserted_anns += added
                if is_invalid:
                    skipped_rlc_invalid += 1
                if i % step == 0 or i == total_anns:
                    print(f"[anns] done {i}/{total_anns}, left {total_anns - i}", flush=True)

            if claude_rows:
                cur.execute(
                    """
                    INSERT INTO annotators (name, role)
                    VALUES (%s, %s)
                    ON DUPLICATE KEY UPDATE annotator_id = LAST_INSERT_ID(annotator_id);
                    """,
                    ("claude_model", "model"),
                )
                claude_ann_id = cur.lastrowid

                for i, r in enumerate(claude_rows, start=1):
                    doc_pk = doc_id_map.get((r.get("document_id") or "").strip())
                    try:
                        sent_idx = max(1, int(r.get("sentence_index") or 1))
                    except ValueError:
                        sent_idx = 1
                    sent_text = (r.get("text") or "").strip()
                    sent_pk = (
                        doc_sent_to_pk.get((doc_pk, sent_idx)) if doc_pk else None
                    ) or text_to_sent_id.get(sent_text)
                    if not sent_pk:
                        continue

                    for tag, span, corr in parse_claude_annotations(r):
                        added, is_invalid = insert_annotation_safe(
                            cur,
                            (sent_pk, claude_ann_id, tag, span[:500], corr[:500], 0.80, "pending"),
                        )
                        inserted_claude += added
                        if is_invalid:
                            skipped_claude_invalid += 1
                    if i % step == 0 or i == total_claude:
                        print(f"[claude] done {i}/{total_claude}, left {total_claude - i}", flush=True)

        conn.commit()

    print(
        f"docs={len(doc_id_map)} sents={len(sent_id_map)} "
        f"rlc_anns={inserted_anns} (skipped_invalid={skipped_rlc_invalid}) "
        f"claude_anns={inserted_claude} (skipped_invalid={skipped_claude_invalid})",
        flush=True,
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--limit-docs", type=int, default=50)
    parser.add_argument("--no-claude", action="store_true")
    parser.add_argument("--step", type=int, default=1000)
    args = parser.parse_args()
    run_import(limit_docs=args.limit_docs, include_claude=not args.no_claude, step=max(1, args.step))