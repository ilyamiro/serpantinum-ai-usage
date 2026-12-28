import http.client
import json
import os
import re
import select
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from contextlib import closing
from datetime import datetime, timedelta
from pathlib import Path

try:
    from compression import zstd
except ImportError:
    zstd = None

DAYS = 7
CACHE = 3
UNREADABLE = (OSError, EOFError, zstd.ZstdError) if zstd else (OSError, EOFError)
HOME = Path.home()
CLAUDE = Path(os.environ.get("CLAUDE_CONFIG_DIR") or HOME / ".claude")
CODEX = Path(os.environ.get("CODEX_HOME") or HOME / ".codex")
ANTIGRAVITY = [HOME / ".gemini" / name for name in ("antigravity-cli", "antigravity")]
OPENCODE = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local" / "share") / "opencode"

today = datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
since = (today - timedelta(days=DAYS - 1)).timestamp()


class Problem(Exception):
    pass


class StayOnHost(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *request):
        return None


def read_json(path):
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def seconds(stamp):
    return datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()


def program(name):
    found = shutil.which(name) or shutil.which(name, path=HOME / ".local" / "bin")
    if not found:
        raise Problem("no_program")
    return found


def fetch(url, token, headers):
    request = urllib.request.Request(url, headers={
        "Authorization": "Bearer " + token,
        "Accept": "application/json",
        "User-Agent": "serpantinum-ai-usage",
        **headers,
    })
    with urllib.request.build_opener(StayOnHost).open(request, timeout=15) as answer:
        return json.load(answer)


def limit(minutes, used, resets, name=""):
    return {"minutes": minutes, "used": max(0, min(100, float(used))), "resets": resets or 0, "name": name}


def scan(db, paths, markers, parse):
    for path in paths:
        try:
            scan_file(db, path, markers, parse)
        except UNREADABLE as error:
            print(f"{path}: {error}", file=sys.stderr)


def scan_file(db, path, markers, parse):
    info = path.stat()
    if info.st_mtime < since:
        return
    row = db.execute("SELECT offset, state FROM files WHERE path = ?", (str(path),)).fetchone()
    offset, state = (row[0], json.loads(row[1])) if row and row[0] <= info.st_size else (0, {})
    if offset == info.st_size:
        return
    packed = path.suffix == ".zst"
    if packed and zstd is None:
        return
    with zstd.open(path) if packed else path.open("rb") as lines:
        if not packed:
            lines.seek(offset)
        for line in lines:
            if not line.endswith(b"\n"):
                break
            offset += len(line)
            if not any(marker in line for marker in markers):
                continue
            try:
                row = parse(json.loads(line), state, path)
                if row:
                    save(db, *row)
            except (ValueError, KeyError, TypeError, AttributeError, OverflowError, RecursionError):
                continue
    db.execute("REPLACE INTO files VALUES (?, ?, ?)", (str(path), info.st_size if packed else offset, json.dumps(state)))


def save(db, key, moment, model, fresh, output, cached, session=None):
    if moment < since or fresh + output + cached <= 0:
        return
    db.execute(
        "INSERT INTO usage VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (key) DO UPDATE SET time = excluded.time, model = excluded.model,"
        " input = excluded.input, output = excluded.output, cached = excluded.cached WHERE excluded.output >= usage.output",
        (key, moment, model, fresh, output, cached))
    if session:
        db.execute("INSERT OR IGNORE INTO replies VALUES (?, ?)", (session, key))


def spend(db, key, moment, dollars):
    if moment >= since and isinstance(dollars, (int, float)) and 0 < dollars < 1e9:
        db.execute("REPLACE INTO spent VALUES (?, ?, ?)", (key, moment, dollars))


def claude_line(entry, state, path):
    if entry["type"] == "cost-state":
        start = entry["startTime"] / 1000
        models = {}
        for model, used in entry["modelUsage"].items():
            counts = (used["inputTokens"] + used["cacheCreationInputTokens"], used["outputTokens"], used["cacheReadInputTokens"])
            model = model.removesuffix("[1m]")
            models[model] = [sum(pair) for pair in zip(counts, models.get(model, (0, 0, 0)))]
        state.setdefault("totals", []).append(
            {"start": start, "session": entry["sessionId"], "time": max(start, state.get("last", 0)), "until": None, "models": models, "cost": entry.get("totalCostUSD")})
        return None
    if entry["type"] != "assistant":
        return None
    message = entry["message"]
    usage = message["usage"]
    moment = state["last"] = seconds(entry["timestamp"])
    for total in state.get("totals", []):
        total["until"] = total["until"] or moment
    return (
        f"{message['id']}:{entry.get('requestId')}", moment, message["model"],
        usage.get("input_tokens", 0) + usage.get("cache_creation_input_tokens", 0),
        usage.get("output_tokens", 0), usage.get("cache_read_input_tokens", 0), entry["sessionId"],
    )


def codex_line(entry, state, path):
    payload = entry["payload"]
    if entry["type"] == "turn_context":
        state["model"] = payload.get("model") or state.get("model")
        return None
    if entry["type"] == "token_usage_record":
        state["records"] = True
        usage = payload["usage"]
        key = f"{payload['response_id']}:{payload['thread_token_usage']['total_tokens']}"
    elif payload.get("type") == "token_count" and not state.get("records"):
        usage = payload["info"]["last_token_usage"]
        total = payload["info"]["total_token_usage"]
        if total == state.get("total"):
            return None
        state["total"] = total
        key = f"{entry['timestamp']}:{total['total_tokens']}"
    else:
        return None
    cached = usage.get("cached_input_tokens", 0)
    return key, seconds(entry["timestamp"]), payload.get("model") or state.get("model") or "", max(0, usage["input_tokens"] - cached), usage["output_tokens"], cached


def antigravity_line(entry, state, path):
    if entry.get("model"):
        state["model"] = re.sub(r"(-tiered)?-(none|low|medium|high|xhigh|max)$", "", entry["model"])
    return (
        f"{path}:{entry['step_index']}", seconds(entry["created_at"]), state.get("model") or "",
        entry["input_tokens"] + entry.get("cache_write_tokens", 0), entry.get("output_tokens", 0), entry.get("cache_read_tokens", 0),
    )


def claude_usage(db):
    scan(db, (CLAUDE / "projects").rglob("*.jsonl"), [b'"usage"', b'"cost-state"'], claude_line)
    claude_background(db)


def claude_background(db):
    processes = {}
    for (state,) in db.execute("SELECT state FROM files"):
        for total in json.loads(state).get("totals", []):
            if total["start"] >= since:
                processes.setdefault(total["start"], []).append(total)
    sessions = {}
    for session, key, *reply in db.execute("SELECT session, key, time, model, input, output, cached FROM replies JOIN usage USING (key)"):
        sessions.setdefault(session, {})[key] = reply
    for start, totals in processes.items():
        own = {key for total in totals for key in sessions.get(total["session"], ())}
        replies = {key: reply for held in sessions.values() if not own.isdisjoint(held) for key, reply in held.items()}
        db.execute("DELETE FROM usage WHERE key GLOB ?", (f"background:{start}:*",))
        db.execute("DELETE FROM spent WHERE key GLOB ?", (f"{start}:*",))
        counted = {}
        paid = 0
        for index, total in enumerate(sorted(totals, key=lambda total: total["time"])):
            replied = {}
            for moment, model, *counts in replies.values():
                if start <= moment and (total["until"] is None or moment < total["until"]):
                    replied[model] = [sum(pair) for pair in zip(counts, replied.get(model, (0, 0, 0)))]
            extra = {model: [max(0, whole - seen) for whole, seen in zip(counts, replied.get(model, (0, 0, 0)))] for model, counts in total["models"].items()}
            for kind in range(3):
                room = max(0, sum(counts[kind] for counts in total["models"].values()) - sum(counts[kind] for counts in replied.values()))
                claimed = sum(counts[kind] for counts in extra.values())
                for counts in extra.values():
                    counts[kind] = counts[kind] * min(room, claimed) // max(1, claimed)
            for model, counts in extra.items():
                before = counted.get(model, (0, 0, 0))
                save(db, f"background:{start}:{index}:{model}", total["time"], model, *(max(0, new - old) for new, old in zip(counts, before)))
                counted[model] = [max(pair) for pair in zip(counts, before)]
            cost = total["cost"] if isinstance(total["cost"], (int, float)) else 0
            spend(db, f"{start}:{index}", total["time"], cost - paid)
            paid = max(paid, cost)


def codex_usage(db):
    paths = [path for folder in ("sessions", "archived_sessions") for path in (CODEX / folder).rglob("*.jsonl*")]
    scan(db, paths, [b'"token_count"', b'"token_usage_record"', b'"turn_context"'], codex_line)


def antigravity_usage(db):
    paths = [path for root in ANTIGRAVITY for path in root.glob("brain/*/.system_generated/logs/transcript.jsonl")]
    scan(db, paths, [b'"input_tokens"'], antigravity_line)


def opencode_store():
    return closing(sqlite3.connect((OPENCODE / "opencode.db").as_uri() + "?mode=ro", uri=True, timeout=5))


def opencode_usage(db):
    if not (OPENCODE / "opencode.db").is_file():
        return
    with opencode_store() as store:
        tables = {name for (name,) in store.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
        rows = []
        if "message" in tables:
            rows += store.execute(
                "SELECT m.id, m.data FROM message m JOIN session s ON s.id = m.session_id"
                " WHERE m.time_created >= ? AND json_extract(m.data, '$.time.created') >= s.time_created", (since * 1000,))
        if "session_message" in tables:
            rows += store.execute(
                "SELECT m.id, m.data FROM session_message m JOIN session_v2 s ON s.id = m.session_id"
                " WHERE m.time_created >= ? AND (s.fork_session_id IS NULL OR m.time_created >= s.time_created)", (since * 1000,))
    for key, data in rows:
        try:
            entry = json.loads(data)
            tokens = entry.get("tokens")
            if not tokens:
                continue
            cache = tokens.get("cache") or {}
            save(db, key, entry["time"]["created"] / 1000, entry.get("modelID") or (entry.get("model") or {}).get("id") or "",
                 tokens.get("input", 0) + cache.get("write", 0), tokens.get("output", 0) + tokens.get("reasoning", 0), cache.get("read", 0))
            spend(db, key, entry["time"]["created"] / 1000, entry.get("cost"))
        except (ValueError, KeyError, TypeError, AttributeError, OverflowError):
            continue


def claude_pays_per_use():
    account = read_json((CLAUDE if os.environ.get("CLAUDE_CONFIG_DIR") else HOME) / ".claude.json")
    settings = read_json(CLAUDE / "settings.json")
    env = {**os.environ, **(settings.get("env") or {})}
    names = ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY")
    approved = (account.get("customApiKeyResponses") or {}).get("approved")
    return bool(account.get("primaryApiKey") or approved or settings.get("apiKeyHelper") or any(env.get(name) for name in names))


def claude_limits():
    login = read_json(CLAUDE / ".credentials.json").get("claudeAiOauth") or {}
    if (not login.get("accessToken") or login.get("expiresAt", 0) <= time.time() * 1000) and claude_pays_per_use():
        return "", []
    if not login.get("accessToken"):
        raise Problem("signed_out")
    if login.get("expiresAt", 0) <= time.time() * 1000:
        raise Problem("expired")
    answer = fetch("https://api.anthropic.com/api/oauth/usage", login["accessToken"], {"anthropic-beta": "oauth-2025-04-20"})
    limits = []
    for key, minutes in (("five_hour", 300), ("seven_day", 10080)):
        window = answer.get(key)
        if window and window.get("utilization") is not None:
            limits.append(limit(minutes, window["utilization"], window.get("resets_at") and seconds(window["resets_at"])))
    for entry in answer.get("limits") or []:
        model = (entry.get("scope") or {}).get("model") or {}
        if model.get("display_name") and entry.get("percent") is not None:
            minutes = 10080 if "week" in entry.get("kind", "") else 300
            limits.append(limit(minutes, entry["percent"], entry.get("resets_at") and seconds(entry["resets_at"]), model["display_name"]))
    spend = answer.get("spend") or {}
    if not limits and spend.get("limit") and spend.get("percent") is not None:
        limits.append({**limit(0, spend["percent"], 0), "spending": True})
    return (login.get("subscriptionType") or "").capitalize(), limits


CODEX_PLANS = {
    "pro": "Pro 200",
    "prolite": "Pro 100",
    "promax": "Pro 500",
    "team": "Business",
    "self_serve_business_usage_based": "Business",
    "self_serve_business_prolite": "Business Premium",
    "business": "Enterprise",
    "ent26": "Enterprise",
    "enterprise_cbp_automation": "Enterprise (Automation)",
    "enterprise_cbp_usage_based": "Enterprise",
    "hc_consumption": "Enterprise",
    "law": "Enterprise",
    "finserv": "Enterprise",
    "edu_plus": "Edu Plus",
    "edu_pro": "Edu Pro",
    "sci": "Academic Researchers",
    "sci_plus": "Academic Researchers Plus",
}


def codex_limits():
    settings = CODEX / "config.toml"
    settings = settings.read_text(encoding="utf-8") if settings.is_file() else ""
    login = read_json(CODEX / "auth.json")
    if not login and "cli_auth_credentials_store" not in settings:
        if os.environ.get("CODEX_API_KEY") or re.search(r"^\s*model_provider\s*=\s*[\"'](?!openai[\"'])", settings, re.MULTILINE):
            return "", []
        raise Problem("signed_out")
    if login.get("OPENAI_API_KEY") and not login.get("tokens"):
        return "", []
    server = subprocess.Popen([program("codex"), "app-server"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    pending = bytearray()
    try:
        ask(server, pending, 1, "initialize", {"clientInfo": {"name": "serpantinum-ai-usage", "version": "1"}})
        server.stdin.write(b'{"method":"initialized","params":{}}\n')
        answer = ask(server, pending, 2, "account/rateLimits/read", {})
    finally:
        server.terminate()
        try:
            server.wait(5)
        except subprocess.TimeoutExpired:
            server.kill()
            server.wait()
    if "error" in answer:
        message = answer["error"]["message"]
        if message.startswith("chatgpt authentication required"):
            return "", []
        raise Problem("signed_out" if message.startswith("codex account authentication required") or "failed: 401" in message else "failed")
    answer = answer["result"]
    main = answer["rateLimits"]
    limits = []
    for key, bucket in (answer.get("rateLimitsByLimitId") or {main.get("limitId"): main}).items():
        name = "" if key == main.get("limitId") else bucket.get("limitName") or key
        for window in (bucket.get("primary"), bucket.get("secondary")):
            if window:
                limits.append(limit(window.get("windowDurationMins") or 0, window["usedPercent"], window.get("resetsAt"), name))
    spending = main.get("individualLimit")
    if spending:
        limits.append({**limit(0, 100 - spending["remainingPercent"], spending.get("resetsAt")), "spending": True})
    limits.sort(key=lambda entry: entry["name"] != "")
    plan = main.get("planType") or ""
    return CODEX_PLANS.get(plan) or plan.replace("_", " ").capitalize(), limits


def ask(server, pending, number, method, params):
    server.stdin.write(json.dumps({"id": number, "method": method, "params": params}).encode() + b"\n")
    server.stdin.flush()
    end = time.monotonic() + 15
    while select.select([server.stdout], [], [], max(0, end - time.monotonic()))[0]:
        chunk = os.read(server.stdout.fileno(), 65536)
        if not chunk:
            break
        pending += chunk
        while b"\n" in pending:
            line, _, rest = pending.partition(b"\n")
            pending[:] = rest
            answer = json.loads(line)
            if answer.get("id") == number:
                return answer
    raise Problem("failed")


def antigravity_limits():
    with tempfile.TemporaryDirectory() as folder:
        os.symlink(shutil.which("true"), os.path.join(folder, "xdg-open"))
        done = subprocess.run(
            [program("agy"), "-p", "/usage", "--output-format", "json", "--log-file", "/dev/null", "--no-server"],
            env={**os.environ, "PATH": folder + os.pathsep + os.environ["PATH"]},
            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=40)
    if "authentication required" in (done.stdout + done.stderr).lower():
        raise Problem("signed_out")
    groups = json.loads(done.stdout)["command"]["data"]["groups"]
    limits = []
    for group in groups:
        for bucket in sorted(group["buckets"], key=lambda bucket: bucket["window"] != "5h"):
            used = 100 - 100 * bucket.get("remaining_fraction", 0)
            name = "" if "gemini" in group["name"].lower() else group["name"].removesuffix(" models")
            if used > 0 or not name:
                resets = bucket.get("reset_time")
                limits.append(limit(300 if bucket["window"] == "5h" else 10080, used, resets and seconds(resets), name))
    return "", limits


def opencode_limits():
    logins = []
    if (OPENCODE / "opencode.db").is_file():
        with opencode_store() as store:
            if store.execute("SELECT 1 FROM sqlite_master WHERE name = 'credential'").fetchone():
                for name in ("opencode-go", "opencode"):
                    row = store.execute(
                        "SELECT value FROM credential WHERE integration_id = ? ORDER BY active DESC, time_created DESC, id DESC LIMIT 1", (name,)).fetchone()
                    if row:
                        logins.append(json.loads(row[0]))
    saved = read_json(OPENCODE / "auth.json")
    logins += [saved.get(name) or {} for name in ("opencode-go", "opencode")]
    problem = ""
    for login in logins:
        token = login.get("access") or login.get("key")
        if not token:
            continue
        if 0 < login.get("expires", 0) <= time.time() * 1000:
            problem = "expired"
            continue
        details = login.get("metadata") or {}
        server = urllib.parse.urlsplit(details.get("server") or "https://opencode.ai")
        host = "https://opencode.ai" if server.hostname == "console.opencode.ai" else f"{server.scheme}://{server.netloc}"
        try:
            answer = fetch(host + "/zen/go/v1/usage", token, {"x-opencode-org-id": details["orgID"]} if details.get("orgID") else {})
        except urllib.error.HTTPError as error:
            if error.code not in (401, 403):
                raise
            if error.code == 401:
                problem = problem or "signed_out"
            continue
        usage = answer.get("usage") or answer
        limits = []
        for key, minutes in (("rolling", 300), ("weekly", 10080), ("monthly", 43200)):
            window = usage.get(key) or usage.get(key + "Usage")
            if window:
                used = 100 if window.get("status") == "rate-limited" else window["percent"] if "percent" in window else window["usagePercent"]
                resets = seconds(window["resetsAt"]) if window.get("resetsAt") else window.get("resetInSec") and time.time() + window["resetInSec"]
                limits.append(limit(minutes, used, resets))
        if not limits:
            raise Problem("failed")
        return "Go", limits
    if problem:
        raise Problem(problem)
    return "", []


ASSISTANTS = {
    "claude": ([CLAUDE / "projects", CLAUDE / ".credentials.json"], claude_usage, claude_limits),
    "codex": ([CODEX / "sessions", CODEX / "auth.json"], codex_usage, codex_limits),
    "antigravity": (ANTIGRAVITY, antigravity_usage, antigravity_limits),
    "opencode": ([OPENCODE / "opencode.db", OPENCODE / "auth.json"], opencode_usage, opencode_limits),
}


def read_limits(db, collect, online):
    try:
        if not online:
            raise Problem("no_network")
        plan, limits = collect()
        db.execute("REPLACE INTO limits VALUES (1, ?, ?, ?)", (time.time(), plan, json.dumps(limits)))
        problem = ""
    except Problem as error:
        problem = str(error)
    except urllib.error.HTTPError as error:
        problem = "expired" if error.code in (401, 403) else "failed"
    except (BrokenPipeError, http.client.HTTPException, ValueError, KeyError, TypeError, AttributeError, sqlite3.Error):
        problem = "failed"
    except (OSError, subprocess.SubprocessError):
        problem = "offline"
    checked, plan, limits = db.execute("SELECT time, plan, limits FROM limits").fetchone() or (0, "", "[]")
    if problem in ("failed", "offline") and time.time() - checked < 900:
        problem = ""
    limits = json.loads(limits)
    for entry in limits:
        if 0 < entry["resets"] <= time.time():
            entry.update(used=0, resets=0)
    return {"problem": problem, "checked": checked, "plan": plan, "limits": limits}


def main():
    assistant, folder = sys.argv[1:3]
    traces, collect_usage, collect_limits = ASSISTANTS[assistant]
    if not any(path.exists() for path in traces):
        print(json.dumps({"found": False}))
        return
    os.nice(10)
    cache = Path(folder) / (assistant + ".db")
    cache.touch(0o600)
    with closing(sqlite3.connect(cache, timeout=30)) as db:
        if db.execute("PRAGMA user_version").fetchone()[0] != CACHE:
            db.executescript(f"DROP TABLE IF EXISTS usage; DROP TABLE IF EXISTS files; PRAGMA user_version = {CACHE};")
        db.executescript(
            "CREATE TABLE IF NOT EXISTS usage (key TEXT PRIMARY KEY, time REAL, model TEXT, input INT, output INT, cached INT) WITHOUT ROWID;"
            "CREATE TABLE IF NOT EXISTS files (path TEXT PRIMARY KEY, offset INT, state TEXT) WITHOUT ROWID;"
            "CREATE TABLE IF NOT EXISTS replies (session TEXT, key TEXT, PRIMARY KEY (session, key)) WITHOUT ROWID;"
            "CREATE TABLE IF NOT EXISTS spent (key TEXT PRIMARY KEY, time REAL, dollars REAL) WITHOUT ROWID;"
            "CREATE TABLE IF NOT EXISTS limits (id INTEGER PRIMARY KEY, time REAL, plan TEXT, limits TEXT);")
        db.execute("DELETE FROM usage WHERE time < ?", (since,))
        db.execute("DELETE FROM spent WHERE time < ?", (since,))
        db.execute("DELETE FROM replies WHERE key NOT IN (SELECT key FROM usage)")
        db.executemany("DELETE FROM files WHERE path = ?", [row for row in db.execute("SELECT path FROM files").fetchall() if not os.path.exists(row[0])])
        try:
            collect_usage(db)
        except (OSError, sqlite3.Error) as error:
            print(error, file=sys.stderr)
        db.commit()
        report = {"found": True, **read_limits(db, collect_limits, "--offline" not in sys.argv)}
        db.commit()
        used = {day: counts for day, *counts in db.execute(
            "SELECT date(time, 'unixepoch', 'localtime') AS day, sum(input), sum(output), sum(cached) FROM usage GROUP BY day")}
        dates = [(today - timedelta(days=back)).strftime("%Y-%m-%d") for back in reversed(range(DAYS))]
        report["days"] = [dict(zip(("date", "input", "output", "cached"), [date, *used.get(date, (0, 0, 0))])) for date in dates]
        report["spent"] = db.execute("SELECT total(dollars) FROM spent").fetchone()[0]
        report["models"] = [{"id": model, "tokens": tokens} for model, tokens in db.execute(
            "SELECT model, sum(input + output + cached) AS tokens FROM usage GROUP BY model ORDER BY tokens DESC")]
    print(json.dumps(report))


main()
