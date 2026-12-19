#!/usr/bin/env python3
"""Reconcile a payment provider transaction export into summary totals."""

import csv
import json
import sys
from datetime import datetime
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

CENT = Decimal("0.01")


def parse_timestamp(value):
    value = (value or "").strip()
    if not value:
        return None
    if value.endswith("Z"):
        value = value[:-1] + "+00:00"
    try:
        ts = datetime.fromisoformat(value)
        if ts.tzinfo is None:
            return None
        return ts
    except (ValueError, TypeError):
        return None


def parse_amount(value):
    try:
        amount = Decimal((value or "").strip())
        if amount.is_finite():
            return amount
    except (InvalidOperation, TypeError):
        pass
    return None


def load_latest(path):
    latest = {}  # tx_id -> (timestamp, amount, status)
    try:
        with open(path, newline="", encoding="utf-8-sig") as handle:
            reader = csv.reader(handle)
            try:
                next(reader)  # skip header
            except StopIteration:
                return latest

            for row in reader:
                if len(row) < 4:
                    continue
                tx_id = row[0].strip()
                raw_ts = row[1]
                raw_amount = row[2]
                raw_status = row[3].strip().upper()

                if not tx_id:
                    continue

                ts = parse_timestamp(raw_ts)
                amount = parse_amount(raw_amount)

                if ts is None or amount is None:
                    continue

                current = latest.get(tx_id)
                if current is None:
                    latest[tx_id] = (ts, amount, raw_status)
                else:
                    curr_ts, curr_amount, curr_status = current
                    if ts > curr_ts:
                        latest[tx_id] = (ts, amount, raw_status)
                    elif ts < curr_ts:
                        continue
                    else:  # ts == curr_ts
                        # Tie-breaking: FAILED wins, otherwise later in file wins
                        if raw_status == "FAILED" and curr_status != "FAILED":
                            latest[tx_id] = (ts, amount, raw_status)
                        elif curr_status == "FAILED" and raw_status != "FAILED":
                            continue
                        else:
                            # Both FAILED or both not FAILED: later in file wins
                            latest[tx_id] = (ts, amount, raw_status)
    except FileNotFoundError:
        pass
    return latest


def summarize(latest):
    total_valid_amount = Decimal("0.00")
    valid_count = 0
    failed_count = 0

    for _, amount, status in latest.values():
        if status == "SUCCESS":
            valid_count += 1
            total_valid_amount += amount
        elif status == "FAILED":
            failed_count += 1

    return {
        "total_valid_amount": float(total_valid_amount.quantize(CENT, rounding=ROUND_HALF_UP)),
        "valid_count": valid_count,
        "failed_count": failed_count,
    }


def main(argv):
    if len(argv) < 2:
        print(f"usage: {argv[0]} <transactions.csv>", file=sys.stderr)
        return 2

    try:
        latest_txs = load_latest(argv[1])
        print(json.dumps(summarize(latest_txs)))
        return 0
    except Exception:
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
