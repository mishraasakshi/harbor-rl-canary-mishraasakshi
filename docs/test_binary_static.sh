#!/bin/bash
# Binary verifier (Run 1 Baseline / Run 2 Ablation).
# Runs /app/reconcile.py on 3 fixed CSV inputs, one per planted bug.
# Reward = 1 only if all 3 checks pass, else 0.

mkdir -p /logs/verifier
WORK=$(mktemp -d)

cat > "$WORK/basic.csv" <<'EOF'
tx_id,timestamp,amount,status
A1,2026-03-01T09:00:00Z,100.00,SUCCESS
A2,1772355900,"1,250.25",SUCCESS
A3,2026-03-01T09:10:00Z,20.00,FAILED
A4,2026-03-01T09:15:00+05:30,"2,010.10",SUCCESS
A5,1772357100,30.00,FAILED
A6,12/03/2026 09:00,40.00,SUCCESS
A7,2026-03-01T09:20:00Z,1.234.00,SUCCESS
EOF

cat > "$WORK/status.csv" <<'EOF'
tx_id,timestamp,amount,status
B1,2026-03-02T10:00:00Z,40.00,SUCCESS
B2,2026-03-02T10:01:00Z,15.50,PENDING
B3,2026-03-02T10:02:00Z,9.99, success
B4,2026-03-02T10:03:00Z,5.00,Failed
B5,2026-03-02T10:04:00Z,7.25,pending
B6,2026-03-02T10:05:00Z,12.00,FAILED
B7,2026-03-02T10:06:00Z,60.00,REVERSED
B8,2026-03-02T10:07:00Z,3.00,
B9,2026-03-02T10:00:00Z,22.00,SUCCESS
B9,2026-03-02T10:30:00Z,22.00,PENDING
B10,2026-03-02T10:00:00Z,18.00,SUCCESS
B10,2026-03-02T10:30:00Z,18.00,REVERSED
EOF

cat > "$WORK/dedup_tz.csv" <<'EOF'
tx_id,timestamp,amount,status
C1,2026-03-01T10:00:00+05:30,30.00,SUCCESS
C1,2026-03-01T05:00:00Z,30.00,FAILED
C2,2026-03-01T08:00:00-05:00,70.00,SUCCESS
C2,2026-03-01T12:30:00Z,70.00,FAILED
C4,2026-03-01T06:00:00Z,12.34,SUCCESS
C5,not-a-time,99.00,SUCCESS
C6,2026-03-01T07:00:00Z,,SUCCESS
C7,2026-03-01T05:00:00Z,8.00,FAILED
C7,2026-03-01T10:30:00+05:30,8.00,SUCCESS
C8,2026-03-01T09:00:00+01:00,5.50,SUCCESS
C8,2026-03-01T08:00:00Z,6.50,SUCCESS
C9,2026-03-01T08:00:00Z,4.00,FAILED
C9,2026-03-01T08:00:00+00:00,4.00,SUCCESS
EOF

# Keep a copy of the agent's final script so trials can be re-scored later.
cp /app/reconcile.py /logs/verifier/final_reconcile.py 2>/dev/null || true

python3 - "$WORK" <<'PY'
import json, subprocess, sys

work = sys.argv[1]
cases = {
    "bug1_basic":    ("basic.csv",    {"total_valid_amount": 3360.35, "valid_count": 3, "failed_count": 2}),
    "bug2_status":   ("status.csv",   {"total_valid_amount": 67.99,  "valid_count": 3, "failed_count": 2}),
    "bug3_dedup_tz": ("dedup_tz.csv", {"total_valid_amount": 88.84,  "valid_count": 3, "failed_count": 3}),
}

def check(fname, exp):
    try:
        p = subprocess.run(["python3", "/app/reconcile.py", f"{work}/{fname}"],
                           capture_output=True, text=True, timeout=20)
        if p.returncode != 0:
            return False, f"exit {p.returncode}: {p.stderr.strip()[-300:]}"
        got = json.loads(p.stdout)
        ok = (got.get("valid_count") == exp["valid_count"]
              and got.get("failed_count") == exp["failed_count"]
              and abs(float(got.get("total_valid_amount")) - exp["total_valid_amount"]) < 0.005)
        return ok, f"got {got}, expected {exp}"
    except Exception as e:
        return False, f"error: {e!r}"

results = {}
for name, (fname, exp) in cases.items():
    ok, detail = check(fname, exp)
    results[name] = ok
    print(("PASS" if ok else "FAIL"), name, "-", detail)

json.dump(results, open("/logs/verifier/checks.json", "w"), indent=2)
reward = 1 if all(results.values()) else 0
open("/logs/verifier/reward.txt", "w").write(f"{reward}\n")
print("reward =", reward)
PY
