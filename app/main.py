import os
from pathlib import Path
from fastapi import FastAPI, HTTPException, Query
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field
import pymysql
from pymysql.cursors import DictCursor

app = FastAPI(title="RLC Annotation DB API")
STATIC_DIR = Path(__file__).parent / "static"
STATIC_DIR.mkdir(exist_ok=True)
app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")


def get_conn():
    return pymysql.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=int(os.getenv("DB_PORT", "3306")),
        user=os.getenv("DB_USER", "rlc_user"),
        password=os.getenv("DB_PASSWORD", "rlc_password"),
        database=os.getenv("DB_NAME", "rlc_db"),
        charset="utf8mb4",
        cursorclass=DictCursor,
        autocommit=False,
    )


class AnnotationCreate(BaseModel):
    sentence_id: int
    annotator_id: int
    tag_code: str
    quote: str = Field(..., min_length=1)
    correction: str
    confidence: float = Field(default=1.0, ge=0.0, le=1.0)


class StatusUpdate(BaseModel):
    status: str = Field(..., pattern="^(pending|approved|rejected)$")


@app.get("/")
def search_page():
    return FileResponse(STATIC_DIR / "index.html")


@app.get("/stats-page")
def stats_page():
    return FileResponse(STATIC_DIR / "stats.html")


@app.get("/meta")
def get_meta():
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT tag_code, category, description FROM error_tags ORDER BY tag_code;")
            tags = cur.fetchall()
            cur.execute("SELECT annotator_id, name, role FROM annotators ORDER BY annotator_id;")
            annotators = cur.fetchall()
            cur.execute("SELECT DISTINCT native_lang FROM documents ORDER BY native_lang;")
            langs = [r["native_lang"] for r in cur.fetchall()]
    return {"tags": tags, "annotators": annotators, "languages": langs}


@app.get("/sentences")
def list_sentences(
    native_lang: str | None = Query(default=None),
    tag_code: str | None = Query(default=None),
    tags: str | None = Query(default=None),
    match_mode: str = Query(default="all", pattern="^(all|any)$"),
    search: str | None = Query(default=None),
    limit: int = Query(default=40, ge=1, le=200),
):
    conditions = []
    params: list = []
    if native_lang:
        conditions.append("d.native_lang = %s")
        params.append(native_lang)
    if search:
        conditions.append("(s.raw_text LIKE %s OR a.quote LIKE %s)")
        params.extend([f"%{search}%", f"%{search}%"])

    selected_tags: list[str] = []
    if tags:
        selected_tags = [t.strip() for t in tags.split(",") if t.strip()]
    elif tag_code:
        selected_tags = [tag_code.strip()]

    if selected_tags:
        placeholders = ", ".join(["%s"] * len(selected_tags))
        if match_mode == "any":
            conditions.append(
                f"EXISTS (SELECT 1 FROM annotations af WHERE af.sentence_id = s.sentence_id AND af.tag_code IN ({placeholders}))"
            )
            params.extend(selected_tags)
        else:
            conditions.append(
                f"""
                (
                    SELECT COUNT(DISTINCT af.tag_code)
                    FROM annotations af
                    WHERE af.sentence_id = s.sentence_id
                      AND af.tag_code IN ({placeholders})
                ) = %s
                """
            )
            params.extend(selected_tags)
            params.append(len(selected_tags))

    where_sql = f"WHERE {' AND '.join(conditions)}" if conditions else ""
    params.append(limit)

    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                f"""
                SELECT s.sentence_id, s.doc_id, s.sent_index, s.raw_text, s.corrected_text,
                       d.native_lang, d.cefr_level, COUNT(DISTINCT a.ann_id) AS ann_count
                FROM sentences s
                JOIN documents d ON s.doc_id = d.doc_id
                LEFT JOIN annotations a ON s.sentence_id = a.sentence_id
                {where_sql}
                GROUP BY s.sentence_id
                ORDER BY ann_count DESC, s.sentence_id ASC
                LIMIT %s;
                """,
                params,
            )
            return cur.fetchall()


@app.get("/sentences/{sentence_id}/annotations")
def get_sentence_annotations(sentence_id: int):
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT s.*, d.title, d.native_lang, d.cefr_level
                FROM sentences s
                JOIN documents d ON s.doc_id = d.doc_id
                WHERE s.sentence_id = %s;
                """,
                (sentence_id,),
            )
            sentence = cur.fetchone()
            if not sentence:
                raise HTTPException(status_code=404, detail="Предложение не найдено")
            cur.execute(
                """
                SELECT a.ann_id, a.tag_code, t.category, a.quote, a.correction,
                       a.confidence, a.status, ann.name AS annotator, ann.role
                FROM annotations a
                JOIN error_tags t ON a.tag_code = t.tag_code
                JOIN annotators ann ON a.annotator_id = ann.annotator_id
                WHERE a.sentence_id = %s
                ORDER BY a.ann_id;
                """,
                (sentence_id,),
            )
            annotations = cur.fetchall()
    return {"sentence": sentence, "annotations": annotations}


@app.post("/annotations", status_code=201)
def create_annotation(item: AnnotationCreate):
    try:
        with get_conn() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO annotations (sentence_id, annotator_id, tag_code, quote, correction, confidence)
                    VALUES (%s, %s, %s, %s, %s, %s);
                    """,
                    (
                        item.sentence_id,
                        item.annotator_id,
                        item.tag_code,
                        item.quote,
                        item.correction,
                        item.confidence,
                    ),
                )
                new_id = cur.lastrowid
                cur.execute("SELECT * FROM annotations WHERE ann_id = %s;", (new_id,))
                row = cur.fetchone()
            conn.commit()
            return row
    except pymysql.err.OperationalError as e:
        if e.args and e.args[0] == 1644:
            raise HTTPException(status_code=400, detail="Тег не входит в список валидных тегов")
        raise HTTPException(status_code=500, detail=str(e))
    except pymysql.err.IntegrityError as e:
        code = e.args[0] if e.args else None
        if code == 1062:
            raise HTTPException(status_code=409, detail="Такая аннотация уже существует")
        if code == 1452:
            raise HTTPException(status_code=400, detail="Неверный внешний ключ")
        raise HTTPException(status_code=400, detail=str(e))


@app.patch("/annotations/{ann_id}/status")
def update_annotation_status(ann_id: int, body: StatusUpdate):
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute("UPDATE annotations SET status = %s WHERE ann_id = %s;", (body.status, ann_id))
            if cur.rowcount == 0:
                raise HTTPException(status_code=404, detail="Аннотация не найдена")
        conn.commit()
    return {"ann_id": ann_id, "status": body.status}


@app.delete("/annotations/{ann_id}")
def delete_annotation(ann_id: int):
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM annotations WHERE ann_id = %s;", (ann_id,))
            if cur.rowcount == 0:
                raise HTTPException(status_code=404, detail="Аннотация не найдена")
        conn.commit()
    return {"deleted": ann_id}


@app.post("/procedures/auto-approve")
def run_auto_approve(min_confidence: float = Query(default=0.9, ge=0.0, le=1.0)):
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute("CALL approve_high_confidence_annotations(%s);", (min_confidence,))
            cur.execute("SELECT ROW_COUNT() AS affected;")
            res = cur.fetchone()
        conn.commit()
    return {"affected": res["affected"] if res else 0}


@app.get("/stats")
def get_stats():
    with get_conn() as conn:
        with conn.cursor() as cur:
            summary = {"documents": 0, "sentences": 0, "annotations": 0}
            by_tag = []
            by_annotator = []
            by_cefr = []
            refreshed_at = None

            try:
                cur.execute("CALL refresh_corpus_stats();")
                conn.commit()
            except pymysql.err.OperationalError:
                pass

            try:
                cur.execute("SELECT * FROM corpus_stats_snapshot ORDER BY snapshot_id;")
                rows = cur.fetchall()
                for r in rows:
                    if not refreshed_at and r.get("refreshed_at"):
                        refreshed_at = str(r["refreshed_at"])
                    grp = r["metric_group"]
                    if grp == "summary":
                        summary[r["metric_key"]] = int(r["cnt_total"])
                    elif grp == "by_tag":
                        by_tag.append({
                            "tag_code": r["metric_key"],
                            "total": int(r["cnt_total"]),
                            "approved": int(r["cnt_approved"]),
                            "pending": int(r["cnt_pending"]),
                            "rejected": int(r["cnt_rejected"]),
                        })
                    elif grp == "by_annotator":
                        by_annotator.append({
                            "name": r["metric_key"],
                            "role": r["secondary_key"],
                            "total": int(r["cnt_total"]),
                        })
                    elif grp == "by_cefr":
                        by_cefr.append({
                            "level": r["metric_key"],
                            "total": int(r["cnt_total"]),
                        })
            except pymysql.err.ProgrammingError:
                cur.execute("SELECT COUNT(*) AS cnt FROM documents;")
                summary["documents"] = int(cur.fetchone()["cnt"])
                cur.execute("SELECT COUNT(*) AS cnt FROM sentences;")
                summary["sentences"] = int(cur.fetchone()["cnt"])
                cur.execute("SELECT COUNT(*) AS cnt FROM annotations;")
                summary["annotations"] = int(cur.fetchone()["cnt"])

            by_tag.sort(key=lambda x: x["total"], reverse=True)
            by_annotator.sort(key=lambda x: x["total"], reverse=True)
            by_cefr.sort(key=lambda x: x["total"], reverse=True)

    return {
        "refreshed_at": refreshed_at,
        "summary": summary,
        "by_tag": by_tag,
        "by_annotator": by_annotator,
        "by_cefr": by_cefr,
    }


@app.post("/stats/refresh")
def refresh_stats():
    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute("CALL refresh_corpus_stats();")
        conn.commit()
    return get_stats()


@app.get("/audit")
def get_audit(limit: int = Query(default=12, ge=1, le=100)):
    with get_conn() as conn:
        with conn.cursor() as cur:
            try:
                cur.execute(
                    """
                    SELECT audit_id, ann_id, old_status, new_status, changed_at
                    FROM annotation_audit
                    ORDER BY audit_id DESC
                    LIMIT %s;
                    """,
                    (limit,),
                )
                return cur.fetchall()
            except pymysql.err.ProgrammingError:
                return []


@app.get("/annotators/{annotator_id}/annotations")
def get_annotator_annotations(annotator_id: int, status: str | None = Query(default=None)):
    sql = """
        SELECT a.ann_id, a.sentence_id, a.tag_code, a.quote, a.correction,
               a.confidence, a.status, s.raw_text
        FROM annotations a
        JOIN sentences s ON a.sentence_id = s.sentence_id
        WHERE a.annotator_id = %s
    """
    params: list = [annotator_id]
    if status:
        sql += " AND a.status = %s"
        params.append(status)
    sql += " ORDER BY a.ann_id DESC LIMIT 30;"

    with get_conn() as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params)
            return cur.fetchall()