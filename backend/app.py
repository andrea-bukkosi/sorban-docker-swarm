import os
from pathlib import Path

import psycopg
from flask import Flask, request
from psycopg.rows import dict_row

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 4096


def connect():
    return psycopg.connect(
        host=os.environ.get("DB_HOST", "db"),
        dbname=os.environ.get("DB_NAME", "tasks"),
        user=os.environ.get("DB_USER", "taskboard"),
        password=Path(os.environ["DB_PASSWORD_FILE"]).read_text().strip(),
        connect_timeout=3,
        row_factory=dict_row,
    )


@app.errorhandler(psycopg.Error)
def database_error(error):
    app.logger.warning("Database operation failed: %s", type(error).__name__)
    return {"error": "Az adatbázis átmenetileg nem elérhető."}, 503


@app.errorhandler(413)
def request_too_large(_error):
    return {"error": "A kérés túl nagy."}, 413


@app.get("/api/health")
def health():
    return {"status": "ok"}


@app.get("/api/tasks")
def list_tasks():
    with connect() as db:
        rows = db.execute(
            "SELECT id, title, done FROM tasks ORDER BY id DESC"
        ).fetchall()
    return {"tasks": rows}


@app.post("/api/tasks")
def create_task():
    data = request.get_json(silent=True)
    title = data.get("title") if isinstance(data, dict) else None
    title = title.strip() if isinstance(title, str) else ""
    if not 1 <= len(title) <= 120 or any(not char.isprintable() for char in title):
        return {"error": "A feladat neve 1–120 nyomtatható karakter legyen."}, 400

    with connect() as db:
        # Serialize inserts so concurrent API replicas respect the demo limit.
        db.execute("LOCK TABLE tasks IN SHARE ROW EXCLUSIVE MODE")
        count = db.execute("SELECT COUNT(*) AS total FROM tasks").fetchone()["total"]
        if count >= 200:
            return {"error": "A bemutatótábla megtelt (200 feladat)."}, 409
        row = db.execute(
            "INSERT INTO tasks (title) VALUES (%s) RETURNING id, title, done", (title,)
        ).fetchone()
    return row, 201


@app.patch("/api/tasks/<int:task_id>")
def update_task(task_id):
    data = request.get_json(silent=True)
    done = data.get("done") if isinstance(data, dict) else None
    if type(done) is not bool:
        return {"error": "A kész állapot logikai érték legyen."}, 400
    if not 1 <= task_id <= 2**31 - 1:
        return {"error": "A feladat nem található."}, 404

    with connect() as db:
        row = db.execute(
            "UPDATE tasks SET done = %s WHERE id = %s RETURNING id, title, done",
            (done, task_id),
        ).fetchone()
    if row is None:
        return {"error": "A feladat nem található."}, 404
    return row
