#!/usr/bin/env python3
import csv
import json
import sys
from datetime import datetime
from decimal import Decimal, ROUND_HALF_UP, InvalidOperation

def parse_timestamp(value):
    value = value.strip()
    if not value:
        return None
    # Handle Z suffix for older Python versions
    if value.endswith('Z'):
        value = value[:-1] + '+00:00'
    try:
        ts = datetime.fromisoformat(value)
        if ts.tzinfo is None:
            return None
        return ts
    except (ValueError, TypeError):
        return None

def parse_amount(value):
    try:
        return Decimal(value.strip())
    except (InvalidOperation, ValueError, TypeError):
        return None

def main():
    if len(sys.argv) != 2:
        sys.exit(2)

    file_path = sys.argv[1]
    latest = {}

    try:
        with open(file_path, mode='r', encoding='utf-8-sig', newline='') as f:
            reader = csv.reader(f)
            try:
                header = next(reader)
            except StopIteration:
                print(json.dumps({"total_valid_amount": 0.0, "valid_count": 0, "failed_count": 0}))
                sys.exit(0)
            
            for row in reader:
                if len(row) < 4:
                    continue
                
                tx_id = row[0].strip()
                raw_ts = row[1]
                raw_amount = row[2]
                raw_status = row[3].strip().upper()

                ts = parse_timestamp(raw_ts)
                amount = parse_amount(raw_amount)

                if ts is None or amount is None:
                    continue

                if tx_id not in latest:
                    latest[tx_id] = (ts, amount, raw_status)
                else:
                    old_ts, old_amount, old_status = latest[tx_id]
                    if ts > old_ts:
                        latest[tx_id] = (ts, amount, raw_status)
                    elif ts < old_ts:
                        continue
                    else: # ts == old_ts
                        if raw_status == 'FAILED':
                            latest[tx_id] = (ts, amount, raw_status)
                        elif old_status == 'FAILED':
                            continue
                        else:
                            # Later in file wins
                            latest[tx_id] = (ts, amount, raw_status)

    except FileNotFoundError:
        sys.exit(1)

    total_valid_amount = Decimal("0.00")
    valid_count = 0
    failed_count = 0

    for _, amount, status in latest.values():
        if status == 'SUCCESS':
            valid_count += 1
            total_valid_amount += amount
        elif status == 'FAILED':
            failed_count += 1

    result = {
        "total_valid_amount": float(total_valid_amount.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)),
        "valid_count": valid_count,
        "failed_count": failed_count
    }
    print(json.dumps(result))
    sys.exit(0)

if __name__ == "__main__":
    main()
