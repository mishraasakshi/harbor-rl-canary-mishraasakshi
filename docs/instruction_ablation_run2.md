The payment reconciliation script at `/app/reconcile.py` is not working correctly. Fix it so that it follows the specification below. Keep it a single Python 3 file using only the standard library.

## Usage

```
python3 /app/reconcile.py <path-to-transactions.csv>
```

The script reads the CSV file given as its only argument and prints a single JSON object to stdout, then exits with status 0.

## Input

A CSV file with a header row and these columns:

```
tx_id,timestamp,amount,status
```

- `tx_id`: a transaction identifier string.
- `timestamp`: either an ISO 8601 date-time that always carries a UTC offset, for example `2026-03-01T10:15:00+05:30`, `2026-03-01T04:45:00Z` or `2026-02-28T23:45:00-05:00`, or a Unix epoch time written as a whole number of seconds, for example `1772355900` (epoch times are always UTC).
- `amount`: a decimal number with at most 2 decimal places, for example `120.50`. Amounts of 1000 or more may use commas as thousands separators, for example `1,250.25` (such fields are quoted in the CSV, as in `"1,250.25"`).
- `status`: one of `SUCCESS`, `FAILED` or `PENDING`. Treat the value case-insensitively and ignore surrounding whitespace (`success`, ` Success ` and `SUCCESS` are all the same status). Any other value, including an empty one, is an unrecognised status.

## Output

```json
{"total_valid_amount": 1234.56, "valid_count": 7, "failed_count": 2}
```

- `total_valid_amount`: the sum of `amount` over all valid transactions, as a JSON number rounded to 2 decimal places.
- `valid_count`: the number of valid transactions.
- `failed_count`: the number of failed transactions.

## Business rules

1. A transaction is **valid** only if its status is `SUCCESS`. A transaction is **failed** only if its status is `FAILED`. `PENDING` transactions are neither valid nor failed and must not be counted anywhere.
2. The same `tx_id` can appear on more than one row (the payment provider re-sends updates). Each `tx_id` is counted **at most once**, using only its row with the **latest timestamp**, whatever the status of that row. Timestamps must be compared as real points in time, and rows for the same `tx_id` may use different UTC offsets. If two rows for the same `tx_id` describe exactly the same point in time, a `FAILED` row wins over any other status (a failure report from the provider is final); otherwise, among equal points in time, the row that appears later in the file wins.
3. Rows with a missing or unparseable `timestamp` or `amount`, or with an unrecognised status, are ignored completely, as if they were not in the file.
4. An empty file (header only) gives `{"total_valid_amount": 0.0, "valid_count": 0, "failed_count": 0}`.

## Before you finish

Do not stop after your first fix. For every business rule above, write a small CSV of your own that exercises that rule (including its edge cases), work out the expected output by hand from the specification, and check that `/app/reconcile.py` prints exactly that. Fix any mismatch, and only finish when every rule is verified.
