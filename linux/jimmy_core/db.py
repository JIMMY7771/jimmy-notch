#!/usr/bin/env python3
"""Phase 2 SQLite Database Engine:
- Categorized Memory System (preference, project, person, general)
- Semantic + FTS5 Search, Deduplication (cosine >= 0.88), and TTL Expiration
- Edit / Delete / Export Memories (JSON & Markdown)
- Cross-Engine Conversation Turns & Conversation Summaries
- Router Metrics (latency, tokens, retries, engine, intent)
- Task Planner & Executor Persistence (task_plans, task_steps)
- Structured Events & Security Audit Trail (with secret redaction).
"""
from __future__ import annotations

import collections
import json
import math
import re
import sqlite3
import subprocess
import time
from pathlib import Path

from .config import ACTIVITY_FILE, DATA_DIR, DB_FILE, MEMORY_FILE, redact_secrets

_STOPWORDS = {
    "the", "and", "for", "with", "that", "this", "from", "are", "was", "were",
    "fla", "men", "mn", "f", "l", "w", "o", "d", "dyal", "3la", "ila", "b", "kifach",
    "chno", "wach", "wech", "ana", "nta", "howa", "hiya", "homa",
}


def _tokenize(text: str) -> dict[str, float]:
    """Build weighted word + character 3-gram TF vector for language-agnostic semantic similarity."""
    clean = re.sub(r"[^a-z0-9\u00c0-\u017f_#-]+", " ", text.lower()).strip()
    words = [w for w in clean.split() if len(w) >= 2 and w not in _STOPWORDS]
    counts: dict[str, float] = collections.defaultdict(float)
    for w in words:
        counts[f"w:{w}"] += 2.0
        if len(w) >= 4:
            counts[f"p:{w[:4]}"] += 1.2
        padded = f"^{w}$"
        for i in range(len(padded) - 2):
            counts[f"g:{padded[i:i+3]}"] += 0.5
    norm = math.sqrt(sum(v * v for v in counts.values())) or 1.0
    return {k: round(v / norm, 4) for k, v in counts.items()}


def _cosine(v1: dict[str, float], v2: dict[str, float]) -> float:
    if not v1 or not v2:
        return 0.0
    if len(v1) > len(v2):
        v1, v2 = v2, v1
    return sum(val * v2.get(k, 0.0) for k, val in v1.items())


def infer_memory_category(fact: str) -> tuple[str, str]:
    """Auto-classify memory into ('preference'|'project'|'person'|'general', entity_tag)."""
    low = fact.lower()
    for p in sorted((Path.home() / "Projects").iterdir(), key=lambda x: len(x.name), reverse=True) if (Path.home() / "Projects").exists() else []:
        if p.is_dir() and p.name.lower() in low:
            return "project", p.name
    if re.search(r"\b(project|repo|git|codebase|~/projects|branch)\b", low):
        return "project", ""
    if re.search(r"\b(khoya|khti|sahbi|sadiqi|friend|contact|phone|numero|whatsapp dyal|email dyal|ismito|smiyto)\b", low):
        return "person", ""
    if re.search(r"\b(prefer|prefers|theme|language|darija|account|dima|bghit dima|style|font|color)\b", low):
        return "preference", ""
    return "general", ""


def _connect() -> sqlite3.Connection:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(DB_FILE), timeout=5.0)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA synchronous=NORMAL")
    conn.execute("PRAGMA wal_autocheckpoint=500")
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS memories (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            fact TEXT NOT NULL UNIQUE,
            tags TEXT NOT NULL DEFAULT '',
            vec_json TEXT NOT NULL DEFAULT '{}',
            created_at REAL NOT NULL,
            access_count INTEGER NOT NULL DEFAULT 0,
            category TEXT NOT NULL DEFAULT 'general',
            entity TEXT NOT NULL DEFAULT '',
            expires_at REAL DEFAULT NULL
        );
        CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
            fact, tags, content='memories', content_rowid='id', tokenize='trigram'
        );
        CREATE TRIGGER IF NOT EXISTS memories_ai AFTER INSERT ON memories BEGIN
            INSERT INTO memories_fts(rowid, fact, tags) VALUES (new.id, new.fact, new.tags);
        END;
        CREATE TRIGGER IF NOT EXISTS memories_ad AFTER DELETE ON memories BEGIN
            INSERT INTO memories_fts(memories_fts, rowid, fact, tags) VALUES('delete', old.id, old.fact, old.tags);
        END;
        CREATE TRIGGER IF NOT EXISTS memories_au AFTER UPDATE ON memories BEGIN
            INSERT INTO memories_fts(memories_fts, rowid, fact, tags) VALUES('delete', old.id, old.fact, old.tags);
            INSERT INTO memories_fts(rowid, fact, tags) VALUES (new.id, new.fact, new.tags);
        END;

        CREATE TABLE IF NOT EXISTS conversation_turns (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_key TEXT NOT NULL DEFAULT 'default',
            ts REAL NOT NULL,
            role TEXT NOT NULL,
            engine TEXT NOT NULL DEFAULT 'fast',
            model TEXT NOT NULL DEFAULT '',
            content TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_conv_session_ts ON conversation_turns(session_key, ts DESC);

        CREATE TABLE IF NOT EXISTS conversation_summaries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_key TEXT NOT NULL,
            ts REAL NOT NULL,
            summary TEXT NOT NULL,
            vec_json TEXT NOT NULL DEFAULT '{}'
        );

        CREATE TABLE IF NOT EXISTS router_metrics (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            req_id TEXT NOT NULL,
            ts REAL NOT NULL,
            intent TEXT NOT NULL,
            engine TEXT NOT NULL,
            model TEXT NOT NULL,
            latency_ms INTEGER NOT NULL DEFAULT 0,
            prompt_tokens INTEGER NOT NULL DEFAULT 0,
            completion_tokens INTEGER NOT NULL DEFAULT 0,
            retries INTEGER NOT NULL DEFAULT 0,
            status TEXT NOT NULL DEFAULT 'ok'
        );
        CREATE INDEX IF NOT EXISTS idx_router_ts ON router_metrics(ts DESC);

        CREATE TABLE IF NOT EXISTS task_plans (
            id TEXT PRIMARY KEY,
            objective TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            current_step INTEGER NOT NULL DEFAULT 0,
            total_steps INTEGER NOT NULL DEFAULT 0,
            report TEXT NOT NULL DEFAULT ''
        );

        CREATE TABLE IF NOT EXISTS task_steps (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            plan_id TEXT NOT NULL,
            step_idx INTEGER NOT NULL,
            title TEXT NOT NULL,
            action_type TEXT NOT NULL,
            payload TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            retries INTEGER NOT NULL DEFAULT 0,
            result TEXT NOT NULL DEFAULT '',
            updated_at REAL NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_steps_plan ON task_steps(plan_id, step_idx ASC);

        CREATE TABLE IF NOT EXISTS events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts REAL NOT NULL,
            date TEXT NOT NULL,
            cmd TEXT NOT NULL,
            engine TEXT NOT NULL DEFAULT 'local',
            level TEXT NOT NULL DEFAULT 'Safe',
            status TEXT NOT NULL DEFAULT 'ok',
            latency_ms INTEGER NOT NULL DEFAULT 0,
            detail TEXT NOT NULL DEFAULT '',
            meta_json TEXT NOT NULL DEFAULT '{}'
        );
        CREATE INDEX IF NOT EXISTS idx_events_ts ON events(ts DESC);
        CREATE INDEX IF NOT EXISTS idx_events_date_cmd ON events(date, cmd);

        CREATE TABLE IF NOT EXISTS security_audit (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            ts REAL NOT NULL,
            level TEXT NOT NULL,
            action TEXT NOT NULL,
            command TEXT NOT NULL,
            decision TEXT NOT NULL,
            reason TEXT NOT NULL DEFAULT '',
            backup_path TEXT NOT NULL DEFAULT ''
        );
        CREATE INDEX IF NOT EXISTS idx_audit_ts ON security_audit(ts DESC);
        """
    )
    # Schema migration for existing memories table if upgraded from Phase 1
    cols = {r[1] for r in conn.execute("PRAGMA table_info(memories)").fetchall()}
    if "category" not in cols:
        conn.execute("ALTER TABLE memories ADD COLUMN category TEXT NOT NULL DEFAULT 'general'")
    if "entity" not in cols:
        conn.execute("ALTER TABLE memories ADD COLUMN entity TEXT NOT NULL DEFAULT ''")
    if "expires_at" not in cols:
        conn.execute("ALTER TABLE memories ADD COLUMN expires_at REAL DEFAULT NULL")
    return conn


_MIGRATED = False


def prune_expired_memories(conn: sqlite3.Connection | None = None):
    now = time.time()
    try:
        if conn is not None:
            conn.execute("DELETE FROM memories WHERE expires_at IS NOT NULL AND expires_at < ?", (now,))
        else:
            with _connect() as c:
                c.execute("DELETE FROM memories WHERE expires_at IS NOT NULL AND expires_at < ?", (now,))
                c.commit()
    except Exception:
        pass


def checkpoint_db(mode: str = "PASSIVE") -> dict:
    """Consolidate and checkpoint SQLite WAL journal file (PASSIVE, FULL, RESTART, TRUNCATE)."""
    valid = {"PASSIVE", "FULL", "RESTART", "TRUNCATE"}
    m = mode.upper() if mode.upper() in valid else "PASSIVE"
    try:
        with _connect() as conn:
            row = conn.execute(f"PRAGMA wal_checkpoint({m})").fetchone()
            conn.commit()
            return {"ok": True, "mode": m, "busy": row[0], "log": row[1], "checkpointed": row[2]}
    except Exception as exc:
        return {"ok": False, "mode": m, "error": str(exc)}


def ensure_migrated():
    global _MIGRATED
    if _MIGRATED:
        return
    _MIGRATED = True
    try:
        with _connect() as conn:
            prune_expired_memories(conn)
            if MEMORY_FILE.exists():
                lines = [
                    ln.strip()[2:].strip()
                    for ln in MEMORY_FILE.read_text(encoding="utf-8", errors="ignore").splitlines()
                    if ln.strip().startswith("- ")
                ]
                now = time.time()
                for fact in lines:
                    if not fact:
                        continue
                    cat, ent = infer_memory_category(fact)
                    vec = json.dumps(_tokenize(fact), ensure_ascii=False)
                    conn.execute(
                        "INSERT OR IGNORE INTO memories(fact, tags, vec_json, created_at, category, entity) VALUES (?, ?, ?, ?, ?, ?)",
                        (fact, cat, vec, now, cat, ent),
                    )
            # Backfill categories for any rows still set to 'general'
            for r in conn.execute("SELECT id, fact, category FROM memories").fetchall():
                if r["category"] == "general":
                    cat, ent = infer_memory_category(r["fact"])
                    if cat != "general":
                        conn.execute("UPDATE memories SET category = ?, entity = ? WHERE id = ?", (cat, ent, r["id"]))
            conn.commit()
    except Exception:
        pass


def _sync_markdown(conn: sqlite3.Connection):
    try:
        prune_expired_memories(conn)
        rows = conn.execute("SELECT fact FROM memories ORDER BY id ASC").fetchall()
        body = "# Jimmy Persistent Memory\n\n" + "\n".join(f"- {r['fact']}" for r in rows) + "\n"
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        MEMORY_FILE.write_text(body, encoding="utf-8")
    except Exception:
        pass


def add_memory(
    fact: str,
    tags: str = "",
    category: str = "",
    entity: str = "",
    ttl_seconds: float | None = None,
) -> str:
    """Add or deduplicate memory in SQLite with semantic index, category, and optional expiration."""
    ensure_migrated()
    clean_fact = redact_secrets(" ".join(fact.strip().splitlines()).strip())
    if not clean_fact:
        return "Empty memory fact."

    auto_cat, auto_ent = infer_memory_category(clean_fact)
    cat = (category or auto_cat or "general").lower()
    ent = entity or auto_ent
    new_vec_dict = _tokenize(f"{clean_fact} {tags} {cat} {ent}")
    vec_json = json.dumps(new_vec_dict, ensure_ascii=False)
    now = time.time()
    expires_at = (now + ttl_seconds) if (ttl_seconds and ttl_seconds > 0) else None

    dedup_id = None
    with _connect() as conn:
        prune_expired_memories(conn)
        for row in conn.execute("SELECT id, fact, vec_json FROM memories").fetchall():
            if row["fact"].strip().lower() == clean_fact.lower():
                dedup_id = int(row["id"])
                break
            try:
                old_vec = json.loads(row["vec_json"] or "{}")
            except Exception:
                old_vec = _tokenize(row["fact"])
            if _cosine(new_vec_dict, old_vec) >= 0.88:
                dedup_id = int(row["id"])
                break

        if dedup_id is not None:
            conn.execute(
                """UPDATE memories SET fact = ?, tags = ?, vec_json = ?, created_at = ?,
                   category = ?, entity = ?, expires_at = ? WHERE id = ?""",
                (clean_fact, tags or cat, vec_json, now, cat, ent, expires_at, dedup_id),
            )
            action_lbl = f"Updated existing memory #{dedup_id} (deduplicated)"
        else:
            conn.execute(
                """INSERT INTO memories(fact, tags, vec_json, created_at, category, entity, expires_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?)""",
                (clean_fact, tags or cat, vec_json, now, cat, ent, expires_at),
            )
            action_lbl = f"Saved to memory [{cat}]"
        conn.commit()
        _sync_markdown(conn)

    deja_bin = Path.home() / ".local" / "bin" / "deja"
    if deja_bin.exists():
        try:
            subprocess.Popen(
                [str(deja_bin), "remember", clean_fact],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        except Exception:
            pass
    return f"{action_lbl}: {clean_fact}"


def edit_memory(memory_id: int, new_fact: str) -> str:
    ensure_migrated()
    clean_fact = redact_secrets(" ".join(new_fact.strip().splitlines()).strip())
    if not clean_fact:
        return "Empty memory text."
    cat, ent = infer_memory_category(clean_fact)
    vec = json.dumps(_tokenize(f"{clean_fact} {cat} {ent}"), ensure_ascii=False)
    with _connect() as conn:
        cur = conn.execute(
            "UPDATE memories SET fact = ?, category = ?, entity = ?, vec_json = ?, created_at = ? WHERE id = ?",
            (clean_fact, cat, ent, vec, time.time(), int(memory_id)),
        )
        conn.commit()
        _sync_markdown(conn)
        if cur.rowcount == 0:
            return f"Memory #{memory_id} not found."
    return f"Edited memory #{memory_id} [{cat}]: {clean_fact}"


def forget_memory(keyword_or_id: str) -> str:
    ensure_migrated()
    kw = keyword_or_id.strip()
    if not kw:
        return "Nothing to forget."
    with _connect() as conn:
        if kw.lstrip("#").isdigit():
            mid = int(kw.lstrip("#"))
            cur = conn.execute("DELETE FROM memories WHERE id = ?", (mid,))
            conn.commit()
            _sync_markdown(conn)
            return f"Deleted memory #{mid}." if cur.rowcount else f"Memory #{mid} not found."
        low = kw.lower()
        rows = conn.execute("SELECT id, fact FROM memories").fetchall()
        to_del = [r["id"] for r in rows if low in r["fact"].lower()]
        for mid in to_del:
            conn.execute("DELETE FROM memories WHERE id = ?", (mid,))
        conn.commit()
        _sync_markdown(conn)
    return f"Forgot {len(to_del)} item(s) matching '{kw}'."


def list_memories(limit: int = 30, category: str = "", include_meta: bool = False) -> list:
    ensure_migrated()
    with _connect() as conn:
        prune_expired_memories(conn)
        if category:
            rows = conn.execute(
                "SELECT id, fact, category, entity, created_at, expires_at, access_count FROM memories WHERE category = ? ORDER BY id ASC LIMIT ?",
                (category.lower(), limit),
            ).fetchall()
        else:
            rows = conn.execute(
                "SELECT id, fact, category, entity, created_at, expires_at, access_count FROM memories ORDER BY id ASC LIMIT ?",
                (limit,),
            ).fetchall()
        if include_meta:
            return [dict(r) for r in rows]
        return [r["fact"] for r in rows]


def export_memories(dest_path: str = "") -> dict:
    """Export all memories and conversation summaries to a local JSON bundle."""
    ensure_migrated()
    out_file = Path(dest_path).expanduser() if dest_path else (DATA_DIR / "memory_export.json")
    with _connect() as conn:
        prune_expired_memories(conn)
        mems = [dict(r) for r in conn.execute("SELECT id, fact, category, entity, tags, created_at, expires_at, access_count FROM memories ORDER BY id ASC").fetchall()]
        sums = [dict(r) for r in conn.execute("SELECT id, session_key, ts, summary FROM conversation_summaries ORDER BY id DESC LIMIT 30").fetchall()]
    payload = {
        "exported_at": time.time(),
        "count": len(mems),
        "memories": mems,
        "summaries": sums,
    }
    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    return {"ok": True, "path": str(out_file), "count": len(mems)}


def search_memories(query: str, limit: int = 6, max_chars: int = 1200, category: str = "") -> str:
    """Hybrid FTS5 trigram + semantic cosine similarity search over stored memories."""
    ensure_migrated()
    with _connect() as conn:
        prune_expired_memories(conn)
        if category:
            rows = conn.execute(
                "SELECT id, fact, category, entity, vec_json FROM memories WHERE category = ? ORDER BY id ASC",
                (category.lower(),),
            ).fetchall()
        else:
            rows = conn.execute("SELECT id, fact, category, entity, vec_json FROM memories ORDER BY id ASC").fetchall()
        if not rows:
            return ""
        q = (query or "").strip()
        if not q:
            lines = [f"- {r['fact']}" for r in rows[-limit:]]
            text = "\n".join(lines)
            return text[-max_chars:] if len(text) > max_chars else text

        fts_hits: set[int] = set()
        if len(q) >= 3:
            try:
                safe_q = '"' + q.replace('"', ' ') + '"'
                for fr in conn.execute("SELECT rowid FROM memories_fts WHERE memories_fts MATCH ? LIMIT 10", (safe_q,)):
                    fts_hits.add(int(fr[0]))
            except Exception:
                pass

        q_vec = _tokenize(q)
        scored: list[tuple[float, int, str]] = []
        for idx, r in enumerate(rows):
            try:
                m_vec = json.loads(r["vec_json"] or "{}")
            except Exception:
                m_vec = _tokenize(r["fact"])
            sim = _cosine(q_vec, m_vec)
            if int(r["id"]) in fts_hits:
                sim += 0.35
            if r["category"] == "preference" or idx < 3:
                sim += 0.08
            else:
                sim += 0.02
            scored.append((sim, int(r["id"]), r["fact"]))

        scored.sort(key=lambda x: x[0], reverse=True)
        top = scored[:limit]
        for _, mid, _ in top:
            conn.execute("UPDATE memories SET access_count = access_count + 1 WHERE id = ?", (mid,))
        conn.commit()
        picked = [f"- {fact}" for _, _, fact in top]
        text = "\n".join(picked)
        return text[:max_chars]


def record_conversation_turn(session_key: str, role: str, content: str, engine: str = "fast", model: str = ""):
    clean = redact_secrets((content or "").strip())[:2400]
    if not clean:
        return
    skey = session_key or "default"
    try:
        with _connect() as conn:
            conn.execute(
                "INSERT INTO conversation_turns(session_key, ts, role, engine, model, content) VALUES (?, ?, ?, ?, ?, ?)",
                (skey, time.time(), role, engine, model, clean),
            )
            cnt = conn.execute("SELECT COUNT(*) FROM conversation_turns WHERE session_key = ?", (skey,)).fetchone()[0]
            if cnt > 0 and cnt % 10 == 0:
                recent = conn.execute(
                    "SELECT role, content FROM conversation_turns WHERE session_key = ? ORDER BY id DESC LIMIT 10",
                    (skey,),
                ).fetchall()
                summary = " | ".join(f"{r['role']}: {r['content'][:100]}" for r in reversed(recent))
                conn.execute(
                    "INSERT INTO conversation_summaries(session_key, ts, summary, vec_json) VALUES (?, ?, ?, ?)",
                    (skey, time.time(), summary[:1000], json.dumps(_tokenize(summary), ensure_ascii=False)),
                )
            conn.execute(
                """DELETE FROM conversation_turns WHERE id IN (
                    SELECT id FROM conversation_turns WHERE session_key = ? ORDER BY id DESC LIMIT -1 OFFSET 80
                )""",
                (skey,),
            )
            conn.commit()
    except Exception:
        pass


def get_recent_conversation(session_key: str = "default", limit: int = 6) -> list[dict]:
    skey = session_key or "default"
    try:
        with _connect() as conn:
            rows = conn.execute(
                "SELECT role, content, engine, model, ts FROM conversation_turns WHERE session_key = ? ORDER BY id DESC LIMIT ?",
                (skey, limit),
            ).fetchall()
            return [dict(r) for r in reversed(rows)]
    except Exception:
        return []


def list_conversation_sessions(limit: int = 20) -> list[dict]:
    try:
        with _connect() as conn:
            rows = conn.execute(
                """
                SELECT
                    session_key,
                    COUNT(*) AS turns,
                    MAX(ts) AS last_ts,
                    MIN(ts) AS first_ts,
                    (SELECT content FROM conversation_turns c2
                     WHERE c2.session_key = c1.session_key AND c2.role = 'user'
                     ORDER BY c2.id ASC LIMIT 1) AS first_user,
                    (SELECT content FROM conversation_turns c3
                     WHERE c3.session_key = c1.session_key
                     ORDER BY c3.id DESC LIMIT 1) AS last_msg,
                    (SELECT model FROM conversation_turns c4
                     WHERE c4.session_key = c1.session_key AND c4.model != ''
                     ORDER BY c4.id DESC LIMIT 1) AS model
                FROM conversation_turns c1
                WHERE session_key NOT LIKE 'test_sess%'
                GROUP BY session_key
                ORDER BY last_ts DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
            out = []
            for r in rows:
                title = (r["first_user"] or r["last_msg"] or r["session_key"]).strip().replace("\n", " ")
                preview = (r["last_msg"] or "").strip().replace("\n", " ")
                out.append({
                    "session_key": r["session_key"],
                    "title": title[:64],
                    "preview": preview[:90],
                    "turns": int(r["turns"] or 0),
                    "last_ts": float(r["last_ts"] or 0),
                    "model": r["model"] or "",
                })
            return out
    except Exception:
        return []


def save_conversation_summary(session_key: str, summary: str):
    clean = redact_secrets((summary or "").strip())[:1200]
    if not clean:
        return
    try:
        with _connect() as conn:
            conn.execute(
                "INSERT INTO conversation_summaries(session_key, ts, summary, vec_json) VALUES (?, ?, ?, ?)",
                (session_key or "default", time.time(), clean, json.dumps(_tokenize(clean), ensure_ascii=False)),
            )
            conn.commit()
    except Exception:
        pass


def log_router_metric(
    req_id: str,
    intent: str,
    engine: str,
    model: str,
    latency_ms: int,
    prompt_text: str = "",
    completion_text: str = "",
    retries: int = 0,
    status: str = "ok",
):
    p_tok = max(1, len(prompt_text) // 4) if prompt_text else 0
    c_tok = max(1, len(completion_text) // 4) if completion_text else 0
    try:
        with _connect() as conn:
            conn.execute(
                """INSERT INTO router_metrics(req_id, ts, intent, engine, model, latency_ms, prompt_tokens, completion_tokens, retries, status)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (req_id, time.time(), intent, engine, model, int(latency_ms), p_tok, c_tok, int(retries), status),
            )
            conn.commit()
    except Exception:
        pass


def get_router_metrics_summary(limit: int = 20) -> dict:
    try:
        with _connect() as conn:
            agg = conn.execute(
                """SELECT COUNT(*) as total_requests,
                          COALESCE(AVG(latency_ms), 0) as avg_latency_ms,
                          COALESCE(SUM(prompt_tokens + completion_tokens), 0) as total_tokens_est,
                          COALESCE(SUM(retries), 0) as total_retries
                   FROM router_metrics"""
            ).fetchone()
            recent = [
                dict(r)
                for r in conn.execute(
                    "SELECT req_id, ts, intent, engine, model, latency_ms, prompt_tokens, completion_tokens, retries, status FROM router_metrics ORDER BY id DESC LIMIT ?",
                    (limit,),
                ).fetchall()
            ]
            return {
                "total_requests": int(agg["total_requests"] or 0),
                "avg_latency_ms": round(float(agg["avg_latency_ms"] or 0), 1),
                "total_tokens_est": int(agg["total_tokens_est"] or 0),
                "total_retries": int(agg["total_retries"] or 0),
                "recent": recent,
            }
    except Exception:
        return {"total_requests": 0, "avg_latency_ms": 0, "total_tokens_est": 0, "total_retries": 0, "recent": []}


def log_event(
    cmd: str,
    detail: str = "",
    engine: str = "local",
    level: str = "Safe",
    status: str = "ok",
    latency_ms: int = 0,
    meta: dict | None = None,
):
    now = time.time()
    date_str = time.strftime("%Y-%m-%d", time.localtime(now))
    clean_detail = redact_secrets((detail or "").strip())[:240]
    clean_meta = redact_secrets(json.dumps(meta or {}, ensure_ascii=False))
    try:
        with _connect() as conn:
            conn.execute(
                """INSERT INTO events(ts, date, cmd, engine, level, status, latency_ms, detail, meta_json)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (
                    now,
                    date_str,
                    cmd,
                    engine,
                    level,
                    status,
                    int(latency_ms),
                    clean_detail,
                    clean_meta,
                ),
            )
            conn.commit()
    except Exception:
        pass
    try:
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        with ACTIVITY_FILE.open("a", encoding="utf-8") as f:
            f.write(f"{time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(now))} [{level}/{engine}] {cmd} {clean_detail[:160]}\n")
    except Exception:
        pass


def query_events(limit: int = 25, cmd: str = "") -> list[dict]:
    try:
        with _connect() as conn:
            if cmd:
                rows = conn.execute(
                    "SELECT id, ts, date, cmd, engine, level, status, latency_ms, detail FROM events WHERE cmd = ? ORDER BY id DESC LIMIT ?",
                    (cmd, limit),
                ).fetchall()
            else:
                rows = conn.execute(
                    "SELECT id, ts, date, cmd, engine, level, status, latency_ms, detail FROM events ORDER BY id DESC LIMIT ?",
                    (limit,),
                ).fetchall()
            return [dict(r) for r in rows]
    except Exception:
        return []


def log_audit(
    level: str,
    action: str,
    command: str,
    decision: str,
    reason: str = "",
    backup_path: str = "",
):
    try:
        with _connect() as conn:
            conn.execute(
                """INSERT INTO security_audit(ts, level, action, command, decision, reason, backup_path)
                   VALUES (?, ?, ?, ?, ?, ?, ?)""",
                (
                    time.time(),
                    level,
                    action,
                    redact_secrets(command)[:300],
                    decision,
                    redact_secrets(reason)[:200],
                    str(backup_path),
                ),
            )
            conn.commit()
    except Exception:
        pass


def query_audit(limit: int = 25) -> list[dict]:
    try:
        with _connect() as conn:
            rows = conn.execute(
                "SELECT id, ts, level, action, command, decision, reason, backup_path FROM security_audit ORDER BY id DESC LIMIT ?",
                (limit,),
            ).fetchall()
            return [dict(r) for r in rows]
    except Exception:
        return []
