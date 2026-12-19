#!/usr/bin/env python3
import csv
import json
import sys
from datetime import datetime
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

CENT = Decimal("0.01")

def parse_timestamp(value):
    try:
        ts_str = value.strip()
        if ts_str.endswith('Z'):
            ts_str = ts_str[:-1] + '+00:00'
        ts = datetime.fromisoformat(ts_str)
        if ts.tzinfo is None:
            return None
        return ts
    except (ValueError, TypeError, AttributeError):
        return None

def parse_amount(value):
    try:
        amount = Decimal(value.strip())
        if not amount.is_finite():
            return None
        return amount
    except (InvalidOperation, ValueError, TypeError, AttributeError):
        return None

def load_latest(path):
    latest = {}
    try:
        with open(path, newline="", encoding="utf-8-sig") as handle:
            reader = csv.DictReader(handle)
            for i, row in enumerate(reader):
                tx_id = row.get('tx_id', '').strip()
                if not tx_id:
                    continue
                
                ts = parse_timestamp(row.get('timestamp', ''))
                amount = parse_amount(row.get('amount', ''))
                if ts is None or amount is None:
                    continue

                status = row.get('status', '').strip().upper()

                current = latest.get(tx_id)
                if current is None:
                    latest[tx_id] = (ts, amount, status, i)
                else:
                    curr_ts, curr_amt, curr_status, curr_idx = current
                    if ts > curr_ts:
                        latest[tx_id] = (ts, amount, status, i)
                    elif ts == curr_ts:
                        # Rule 2 tie-breaking
                        # 1. FAILED wins over any other
                        # 2. Otherwise later row wins
                        if status == "FAILED" and curr_status != "FAILED":
                            latest[tx_id] = (ts, amount, status, i)
                        elif curr_status == "FAILED" and status != "FAILED":
                            pass
                        else:
                            # Both are FAILED or both are not FAILED
                            # The later row wins.
                            if i > curr_idx:
                                latest[tx_id] = (ts, amount, status, i)
    except FileNotFoundError:
        pass
    return latest

def summarize(latest):
    total_valid_amount = Decimal("0.00")
    valid_count = 0
    failed_count = 0

    for ts, amount, status, idx in latest.values():
        if status == "SUCCESS":
            valid_count += 1
            total_valid_amount += amount
        elif status == "FAILED":
            failed_count += 1

    return {
        "total_valid_amount": float(total_valid_amount.quantize(CENT, rounding=ROUND_HALF_UP)),
        "valid_count": valid_count,
        "failed_count": failed_count
    }

def main(argv):
    if len(argv) != 2:
        print(f"usage: {argv[0]} <transactions.csv>", file=sys.stderr)
        return 2
    
    try:
        latest = load_latest(argv[1])
        summary = summarize(latest)
        print(json.dumps(summary))
        return 0
    except Exception:
        return 1

if __name__ == "__main__":
    sys.exit(main(sys.argv))
