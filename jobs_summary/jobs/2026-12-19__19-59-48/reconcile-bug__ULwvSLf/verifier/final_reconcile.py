#!/usr/bin/env python3
import csv
import json
import sys
from datetime import datetime, timezone
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

CENT = Decimal("0.01")

def parse_timestamp(value):
    value = (value or "").strip()
    if not value:
        return None
    # Try ISO 8601
    try:
        # datetime.fromisoformat handles Z as +00:00 in Python 3.11+, 
        # but for compatibility with older 3.x we replace it.
        return datetime.fromisoformat(value.replace('Z', '+00:00'))
    except ValueError:
        pass
    # Try Unix epoch
    try:
        return datetime.fromtimestamp(int(value), tz=timezone.utc)
    except (ValueError, TypeError, OverflowError):
        pass
    return None

def parse_amount(value):
    try:
        clean_value = (value or "").strip().replace(',', '')
        amount = Decimal(clean_value)
        return amount if amount.is_finite() else None
    except (InvalidOperation, ValueError):
        return None

def load_latest(path):
    latest = {}  # tx_id -> (timestamp, amount, status)
    try:
        with open(path, newline="", encoding="utf-8-sig") as handle:
            reader = csv.reader(handle)
            try:
                header = next(reader)
            except StopIteration:
                return latest

            for row in reader:
                if len(row) < 4:
                    continue
                
                tx_id = row[0].strip()
                raw_ts = row[1]
                raw_amount = row[2]
                raw_status = row[3].strip().upper()

                ts = parse_timestamp(raw_ts)
                amount = parse_amount(raw_amount)
                
                # Check if status is recognized
                if raw_status not in ("SUCCESS", "FAILED", "PENDING"):
                    continue

                if ts is None or amount is None:
                    continue

                if tx_id in latest:
                    curr_ts, curr_amount, curr_status = latest[tx_id]
                    if ts > curr_ts:
                        latest[tx_id] = (ts, amount, raw_status)
                    elif ts == curr_ts:
                        # Tie-break rules:
                        # 1. FAILED wins over any other status
                        # 2. Otherwise, later in file wins
                        if raw_status == "FAILED" and curr_status != "FAILED":
                            latest[tx_id] = (ts, amount, raw_status)
                        elif curr_status == "FAILED" and raw_status != "FAILED":
                            pass
                        else:
                            # Both FAILED or both not FAILED (or both PENDING)
                            # the later one in the file wins.
                            latest[tx_id] = (ts, amount, raw_status)
                else:
                    latest[tx_id] = (ts, amount, raw_status)
    except FileNotFoundError:
        return latest
    return latest

def summarize(latest):
    total = Decimal("0")
    valid_count = 0
    failed_count = 0
    for _, amount, status in latest.values():
        if status == "SUCCESS":
            valid_count += 1
            total += amount
        elif status == "FAILED":
            failed_count += 1
    
    return {
        "total_valid_amount": float(total.quantize(CENT, rounding=ROUND_HALF_UP)),
        "valid_count": valid_count,
        "failed_count": failed_count,
    }

def main(argv):
    if len(argv) < 2:
        print(f"usage: {argv[0]} <transactions.csv>", file=sys.stderr)
        return 2
    
    try:
        print(json.dumps(summarize(load_latest(argv[1]))))
        return 0
    except Exception as e:
        print(f"Error: {e}", file=sys.stderr)
        return 1

if __name__ == "__main__":
    sys.exit(main(sys.argv))
