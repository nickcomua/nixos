"""Send T3 Code "needs you", "done" and "failed" events to a Telegram chat."""

import json
import os
import socket
import sqlite3
import time
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path

POLL_SECONDS = 3
# Events older than this (service was off, network was down) are dropped.
MAX_AGE = timedelta(hours=1)
# A thread must stay finished this long before "Done" is sent, because T3 takes a
# moment to start the next run after background work ends.
SETTLE_SECONDS = 20
STATE = Path(os.environ["STATE_DIRECTORY"]) / "seen.json"

P = "orchestration_v2_projection_"

# Only a thread's newest run counts. It is "completed" only when nothing is left
# that will wake the thread again: a subagent, a subagent result not yet delivered,
# or a background command the agent waits for (dev servers are not "awaited").
QUERY = f"""
WITH events AS (
  SELECT run_id AS id, thread_id, status AS kind, completed_at AS at, NULL AS item
  FROM {P}runs r
  WHERE status IN ('completed', 'failed') AND completed_at > :since
    AND NOT EXISTS (
      SELECT 1 FROM {P}runs n
      WHERE n.thread_id = r.thread_id AND n.ordinal > r.ordinal)
    AND (status = 'failed' OR NOT (
      EXISTS (
        SELECT 1 FROM {P}subagents s
        WHERE s.thread_id = r.thread_id
          AND (s.status IN ('pending', 'queued', 'preparing', 'starting', 'running', 'waiting')
            OR s.completion_delivery_state = 'pending'))
      OR EXISTS (
        SELECT 1 FROM {P}provider_threads h,
          json_each(h.payload_json, '$.pendingBackgroundTasks') b
        WHERE h.thread_id = r.thread_id
          AND json_extract(b.value, '$.awaited') = 1
          AND json_extract(b.value, '$.needsUserAction') IS NOT 1)))
  UNION ALL
  SELECT q.runtime_request_id, q.thread_id, q.kind, q.created_at,
    (SELECT i.payload_json FROM {P}turn_items i
     WHERE i.node_id = q.node_id AND i.type = 'user_input_request' LIMIT 1)
  FROM {P}runtime_requests q
  WHERE q.status = 'pending' AND q.created_at > :since
  UNION ALL
  SELECT i.turn_item_id, i.thread_id, i.type,
    coalesce(json_extract(i.payload_json, '$.startedAt'), i.updated_at), NULL
  FROM {P}runs r JOIN {P}turn_items i ON i.run_id = r.run_id
  WHERE r.status IN ('running', 'waiting')
    AND i.type IN ('secret_request', 'link_request')
    AND i.status IN ('pending', 'running', 'waiting')
)
SELECT e.id, e.kind, e.at, e.item, t.title, p.title
FROM events e
JOIN {P}threads t ON t.thread_id = e.thread_id
LEFT JOIN projection_projects p ON p.project_id = t.project_id
WHERE t.deleted_at IS NULL
  AND json_extract(t.payload_json, '$.lineage.parentThreadId') IS NULL
  AND NOT EXISTS (
    SELECT 1 FROM {P}subagents s WHERE s.child_thread_id = t.thread_id)
ORDER BY e.at
"""


def message(kind, item, title, project):
    if kind == "completed":
        head, body = "✅ Done", ""
    elif kind == "failed":
        head, body = "❌ Failed", ""
    elif kind == "user_input":
        head, body = "❓ Needs your decision", questions(item)
    elif kind == "secret_request":
        head, body = "🔑 Needs a password or token", ""
    elif kind == "link_request":
        head, body = "🔗 Needs you to link a machine", ""
    else:
        head, body = "✋ Needs your approval", kind.replace("_", " ")
    where = f"{project}: {title}" if project else title
    # Telegram rejects messages over 4096 characters.
    head = f"{head} · {socket.gethostname()}"
    return "\n".join(filter(None, [head, where, body]))[:4000]


def questions(item):
    lines = []
    for question in json.loads(item or "{}").get("questions") or []:
        lines += ["", question.get("question", "")]
        lines += [f"• {o.get('label', '')}" for o in question.get("options") or []]
    return "\n".join(lines)


def send(text):
    secrets = Path(os.environ["CREDENTIALS_DIRECTORY"])
    token = (secrets / "token").read_text().strip()
    chat = (secrets / "chat-id").read_text().strip()
    data = urllib.parse.urlencode({"chat_id": chat, "text": text}).encode()
    url = f"https://api.telegram.org/bot{token}/sendMessage"
    with urllib.request.urlopen(url, data, timeout=20) as response:
        response.read()


def save(seen):
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(seen))
    tmp.replace(STATE)


def main():
    db = sqlite3.connect(
        f"file:{urllib.parse.quote(os.environ['T3_DB'])}?mode=ro", uri=True, timeout=10
    )
    first_start = not STATE.exists()
    seen = {} if first_start else json.loads(STATE.read_text())
    finished = {}
    print("watching", flush=True)
    while True:
        since = (datetime.now(timezone.utc) - MAX_AGE).strftime("%Y-%m-%dT%H:%M:%S")
        rows = db.execute(QUERY, {"since": since}).fetchall()
        current = {row[0] for row in rows}
        # Anything outside the window can no longer match, so forget it.
        kept = {k: at for k, at in seen.items() if at > since or k in current}
        changed = kept != seen or first_start
        now = time.monotonic()
        finished = {
            row[0]: finished.get(row[0], now) for row in rows if row[1] == "completed"
        }
        seen = kept
        for event, kind, at, item, title, project in rows:
            if event in seen:
                continue
            if not first_start and now - finished.get(event, 0) < SETTLE_SECONDS:
                continue
            if not first_start:
                try:
                    send(message(kind, item, title, project))
                except OSError as error:
                    # Left unseen, so the next pass retries it.
                    print(f"send failed: {error}", flush=True)
                    time.sleep(30)
                    break
                print(f"sent {kind} {event}", flush=True)
            seen[event] = at
            changed = True
            save(seen)
        if changed:
            save(seen)
        first_start = False
        time.sleep(POLL_SECONDS)


if __name__ == "__main__":
    main()
