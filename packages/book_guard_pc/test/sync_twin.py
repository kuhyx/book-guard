"""Syncs the ledger of one sandbox over a store in memory, with the Python code."""

from dataclasses import replace
import json
import os
from pathlib import Path
import sys

job = json.load(sys.stdin)
os.environ["BOOK_GUARD_ROOT"] = job["root"]

from crdt_sync import Argon2Params

from book_guard import _paths, _sync


class Mem:
    """Files by path."""

    def __init__(self, files: dict[str, str]) -> None:
        self.files = files
        self.puts: list[str] = []

    def _under(self, path: str) -> dict[str, str]:
        start = f"{path}/"
        return {
            k[len(start) :]: v for k, v in self.files.items() if k.startswith(start)
        }

    def list_directory(self, path: str) -> list[str]:
        """The names right under a path."""
        return list(dict.fromkeys(k.split("/")[0] for k in self._under(path)))

    def get_file_text(self, path: str) -> str | None:
        """One file."""
        return self.files.get(path)

    def put_file_text(self, path: str, text: str, *, message: str) -> None:
        """Writes one file."""
        del message
        self.puts.append(path)
        self.files[path] = text

    def delete_file(self, path: str, message: str = "") -> None:
        """Removes one file."""
        del message
        self.files.pop(path, None)

    def get_string_map(self, path: str) -> dict[str, str]:
        """The files right under a path."""
        return {k: v for k, v in self._under(path).items() if "/" not in k}


store = Mem(job["files"])
paths = replace(_paths.paths(), key_file=Path(job["key"]))
done = _sync.sync_ledger(paths, client=store, params=Argon2Params(8, 1, 1))
said = {"ok": done.ok, "merged": done.merged, "reason": done.reason}
print(json.dumps({"files": store.files, "puts": store.puts, "said": said}))
