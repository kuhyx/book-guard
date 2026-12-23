# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""A remote kept in a folder and a second PC, for the ledger-sync tests.

The fake is the whole remote: crdt_sync's own code seals, merges and tracks
revisions against it, so a test sees the bytes a real PC would push.
"""

from __future__ import annotations

from dataclasses import replace
import json
from typing import TYPE_CHECKING, Final

from crdt_sync import Argon2Params

from book_guard import _ledger

if TYPE_CHECKING:
    from pathlib import Path

    from book_guard._paths import Paths

CHEAP: Final = Argon2Params(memory_kib=8, iterations=1, parallelism=1)
"""The key stretch at a cost a test can pay (the real one takes seconds)."""
PASSPHRASE: Final = "demo passphrase"


class DirStore:
    """A ``crdt_sync.RemoteStore`` whose files live under one folder."""

    def __init__(self, root: Path) -> None:
        self.root = root
        self.puts: list[str] = []

    def list_directory(self, path: str) -> list[str]:
        folder = self.root / path
        return sorted(p.name for p in folder.iterdir()) if folder.is_dir() else []

    def get_file_text(self, path: str) -> str | None:
        file = self.root / path
        return file.read_text(encoding="utf-8") if file.is_file() else None

    def put_file_text(self, path: str, text: str, *, message: str) -> None:
        del message
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")
        self.puts.append(path)

    def delete_file(self, path: str, *, message: str = "") -> None:
        del message
        (self.root / path).unlink(missing_ok=True)

    def can_access_remote(self) -> bool:
        return True

    def text(self) -> str:
        """Every byte the remote holds, as one string."""
        files = sorted(p for p in self.root.rglob("*") if p.is_file())
        return "\n".join(f"{p}\n{p.read_text(encoding='utf-8')}" for p in files)


def second_pc(paths: Paths, tmp_path: Path) -> Paths:
    """Another PC: its own data folder and its own signing key."""
    root = tmp_path / "pc-b"
    root.mkdir()
    key = root / "hmac.key"
    key.write_bytes(b"b" * 32)
    return replace(paths, data_dir=root / "data", key_file=key)


def raw_ids(paths: Paths) -> list[str]:
    """The ids in the ledger file, in file order, verified or not."""
    rows = json.loads(paths.ledger.read_text(encoding="utf-8"))["entries"]
    return [row["entry_id"] for row in rows]


def good_ids(paths: Paths) -> list[str]:
    """The ids of the rows this PC's key verifies, in file order."""
    return [e.entry_id for e in _ledger.load(paths.ledger, paths.key_file).entries]
