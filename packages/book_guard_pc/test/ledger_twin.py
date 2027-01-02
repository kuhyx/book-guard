"""Drives the Python ledger for `ledger_twin_test.dart`: one JSON job on stdin."""

import json
from pathlib import Path
import sys

from book_guard import _ledger

job = json.load(sys.stdin)
ledger, key = Path(job["ledger"]), Path(job["key"])
rows = [_ledger.Entry(**row) for row in job["rows"]]
if job["do"] == "append":
    print(json.dumps([_ledger.append(ledger, key, row) for row in rows]))
elif job["do"] == "merge":
    print(_ledger.merge(ledger, key, rows))
else:
    found = _ledger.load(ledger, key)
    print(json.dumps([entry.payload() for entry in found.entries]))
