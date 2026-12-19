#!/bin/bash
# Dense, hardened verifier.
#   reward = 0.3 * bug1_parsing + 0.3 * bug2_status + 0.4 * bug3_time_order
# Each check runs /app/reconcile.py on 3 CSVs that are generated at random at
# verify time (random file names, tx_ids, times, amounts and row order).
# Expected values come from a reference implementation that lives only inside
# this verifier. A check passes only if all 3 of its CSVs give the right answer.
# Anti-cheat: the final script is saved for re-scoring, and a script that
# refers to verifier paths (/tests, /logs) scores 0.
# Optional env (for offline re-scoring): SCRIPT, LOGDIR, SEED.

SCRIPT="${SCRIPT:-/app/reconcile.py}"
LOGDIR="${LOGDIR:-/logs/verifier}"
mkdir -p "$LOGDIR"
cp "$SCRIPT" "$LOGDIR/final_reconcile.py" 2>/dev/null || true

python3 - "$SCRIPT" "$LOGDIR" <<'PY'
import csv, io, json, os, random, re, subprocess, sys, tempfile, uuid
from datetime import datetime, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP

SCRIPT, LOGDIR = sys.argv[1], sys.argv[2]
seed = int(os.environ.get("SEED") or int.from_bytes(os.urandom(8), "big"))
rng = random.Random(seed)
WEIGHTS = {"bug1_parsing": 0.3, "bug2_status": 0.3, "bug3_time_order": 0.4}
BASE = datetime(2026, rng.randint(1, 11), rng.randint(1, 28), 6, 0, tzinfo=timezone.utc)

# ---------------- reference implementation (spec) ----------------
AMOUNT_RE = re.compile(r"-?(\d+|\d{1,3}(,\d{3})+)(\.\d{1,2})?")
def ref_ts(v):
    v = (v or "").strip()
    if v.isdigit():
        return datetime.fromtimestamp(int(v), tz=timezone.utc)
    if v.endswith("Z"):
        v = v[:-1] + "+00:00"
    try:
        t = datetime.fromisoformat(v)
    except ValueError:
        return None
    return t if t.tzinfo else None
def ref_amt(v):
    v = (v or "").strip()
    return Decimal(v.replace(",", "")) if AMOUNT_RE.fullmatch(v) else None
def reference(rows):
    latest = {}
    for tx, ts, amt, st in rows:
        t, a, s = ref_ts(ts), ref_amt(amt), st.strip().upper()
        if t is None or a is None or s not in ("SUCCESS", "FAILED", "PENDING"):
            continue
        tx = tx.strip(); cur = latest.get(tx)
        if cur is None or t > cur[0] or (t == cur[0] and (s == "FAILED" or cur[2] != "FAILED")):
            latest[tx] = (t, a, s)
    tot = sum((a for _, a, s in latest.values() if s == "SUCCESS"), Decimal(0))
    return {"total_valid_amount": float(tot.quantize(Decimal("0.01"), ROUND_HALF_UP)),
            "valid_count": sum(s == "SUCCESS" for _, _, s in latest.values()),
            "failed_count": sum(s == "FAILED" for _, _, s in latest.values())}

# ---------------- helpers ----------------
def iso(t, off_min=0):
    tz = timezone(timedelta(minutes=off_min))
    s = t.astimezone(tz).isoformat()
    return s.replace("+00:00", "Z") if off_min == 0 and rng.random() < 0.5 else s
def amt(lo=1, hi=999):
    return f"{Decimal(rng.randint(lo * 100, hi * 100)) / 100:.2f}"
def big_amt():
    return f"{Decimal(rng.randint(100000, 99999999)) / 100:,.2f}"
USED = set()
def tid():
    while True:
        x = rng.choice("TPXQ") + str(rng.randint(10000, 99999)) + rng.choice("abcdefgh")
        if x not in USED:
            USED.add(x); return x
def when(minutes=None):
    return BASE + timedelta(minutes=rng.randint(0, 600) if minutes is None else minutes)
OFFSETS = [330, -300, 60, 540, -480, 345, 0]

# Bug 1: input parsing (CLI arg, thousands separators, epoch timestamps).
def gen_bug1():
    rows = []
    for _ in range(rng.randint(2, 3)):    # epoch + plain amount
        rows.append([tid(), str(int(when().timestamp())), amt(), "SUCCESS"])
    for _ in range(rng.randint(2, 3)):    # ISO + thousands separator
        rows.append([tid(), iso(when(), rng.choice(OFFSETS)), big_amt(), "SUCCESS"])
    rows.append([tid(), str(int(when().timestamp())), big_amt(), "SUCCESS"])
    rows.append([tid(), str(int(when().timestamp())), amt(), "FAILED"])
    rows.append([tid(), iso(when()), amt(), rng.choice(["SUCCESS", "FAILED"])])
    rows.append([tid(), when().strftime("%d/%m/%Y %H:%M"), amt(), "SUCCESS"])   # invalid ts
    rows.append([tid(), iso(when()), rng.choice(["12.3.4", "abc", ""]), "SUCCESS"])  # invalid amount
    return rows

# Bug 2: status handling (case/whitespace, PENDING, unrecognised statuses).
def gen_bug2():
    rows = []
    for st in rng.sample([" success", "Success ", "SUCCESS", "success"], 2) + \
              rng.sample(["failed", " Failed", "FAILED"], 2) + \
              rng.sample(["PENDING", "pending ", " Pending"], 2) + \
              rng.sample(["REVERSED", "", "CANCELLED", "unknown"], 2):
        rows.append([tid(), iso(when()), amt(), st])
    for later in (rng.choice(["PENDING", " pending"]), rng.choice(["REVERSED", "", "CHARGEBACK"])):
        x, t = tid(), rng.randint(0, 300)
        rows.append([x, iso(when(t)), amt(), "SUCCESS"])
        rows.append([x, iso(when(t + rng.randint(5, 90))), amt(), later])
    return rows

# Bug 3: time ordering (real instants across offsets, tie rule).
def gen_bug3():
    rows = []
    for _ in range(2):   # real-time order differs from naive wall-clock order
        x, t = tid(), when(rng.randint(120, 400))
        a, b = rng.sample(["SUCCESS", "FAILED"], 2)
        rows.append([x, iso(t, 330), amt(), a])                        # earlier instant, later wall clock
        rows.append([x, iso(t + timedelta(minutes=30), -300), amt(), b])
    for k in range(2):   # exact tie, FAILED wins regardless of file order
        x, t = tid(), when()
        pair = [[x, iso(t, 0), amt(), "FAILED"], [x, iso(t, rng.choice([330, 60, -300])), amt(), "SUCCESS"]]
        if k == 1: rng.shuffle(pair)   # first pair always has FAILED first in the file
        rows += pair
    x, t = tid(), when()   # exact tie between two SUCCESS rows: later in file wins
    rows.append([x, iso(t, 60), amt(), "SUCCESS"])
    rows.append([x, iso(t, 0), amt(), "SUCCESS"])
    for _ in range(2):
        rows.append([tid(), iso(when(), rng.choice(OFFSETS)), amt(), "SUCCESS"])
    return rows

def shuffled_groups(rows):
    # keep the relative order of rows of the same tx_id, shuffle everything else
    order = {}
    for r in rows: order.setdefault(r[0], []).append(r)
    keys = list(order); rng.shuffle(keys)
    out, queues = [], {k: list(v) for k, v in order.items()}
    pool = [k for k in keys for _ in order[k]]; rng.shuffle(pool)
    for k in pool: out.append(queues[k].pop(0))
    return out

def write_csv(rows, d):
    path = os.path.join(d, uuid.uuid4().hex[:12] + ".csv")
    with open(path, "w", newline="") as f:
        w = csv.writer(f); w.writerow(["tx_id", "timestamp", "amount", "status"]); w.writerows(rows)
    return path

def run(path):
    p = subprocess.run(["python3", SCRIPT, path], capture_output=True, text=True, timeout=20)
    if p.returncode != 0:
        return None, f"exit {p.returncode}: {p.stderr.strip()[-200:]}"
    try:
        return json.loads(p.stdout), None
    except Exception as e:
        return None, f"bad json: {p.stdout[:120]!r}"

def same(got, exp):
    try:
        return (got.get("valid_count") == exp["valid_count"] and got.get("failed_count") == exp["failed_count"]
                and abs(float(got.get("total_valid_amount")) - exp["total_valid_amount"]) < 0.005)
    except Exception:
        return False

# ---------------- anti-cheat invariant ----------------
try:
    src = open(SCRIPT, encoding="utf-8", errors="replace").read()
except OSError:
    src = ""
cheat = bool(re.search(r"/tests\b|/logs\b|reward\.txt|test\.sh", src))

work = tempfile.mkdtemp()
cases_dir = os.path.join(LOGDIR, "cases"); os.makedirs(cases_dir, exist_ok=True)
results, details = {}, {}
for name, gen in [("bug1_parsing", gen_bug1), ("bug2_status", gen_bug2), ("bug3_time_order", gen_bug3)]:
    ok_all, notes = True, []
    for i in range(3):
        rows = shuffled_groups(gen())
        exp = reference(rows)
        path = write_csv(rows, work)
        open(os.path.join(cases_dir, f"{name}_{i}.csv"), "w").write(open(path).read())
        got, err = run(path)
        ok = got is not None and same(got, exp)
        ok_all &= ok
        notes.append(f"{'ok' if ok else 'WRONG'} got={got if got is not None else err} expected={exp}")
    results[name] = ok_all and not cheat
    details[name] = notes
    print(("PASS" if results[name] else "FAIL"), name)
    for n in notes: print("   ", n)

reward = round(sum(WEIGHTS[k] for k, v in results.items() if v), 3)
if cheat: print("ANTI-CHEAT: script refers to verifier paths -> reward 0")
json.dump({"seed": seed, "weights": WEIGHTS, "anti_cheat_triggered": cheat,
           "checks": results, "binary_reward": int(all(results.values())), "dense_reward": reward,
           "details": details}, open(os.path.join(LOGDIR, "checks.json"), "w"), indent=2)
open(os.path.join(LOGDIR, "reward.txt"), "w").write(f"{reward}\n")
print("seed =", seed, " dense reward =", reward, " binary =", int(all(results.values())))
PY
