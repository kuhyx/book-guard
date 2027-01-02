"""Runs the steps of `steps_twin.dart` with the Python code, in a sandbox."""

import asyncio
from contextlib import redirect_stdout
from dataclasses import replace
import datetime as dt
import io
import json
import logging
import os
from pathlib import Path
import sys
import time
import types

import numpy as np

job = json.load(sys.stdin)
os.environ["BOOK_GUARD_ROOT"] = job["root"]

# The tests have no Kindle book, and this PC has no such package any more.
sys.modules.setdefault("mobi", types.ModuleType("mobi"))

from book_guard import (
    _accept,
    _anchor,
    _app_handlers,
    _autogrant,
    _bonus,
    _books,
    _cli,
    _ebook,
    _ebook_credit,
    _ebook_sessions,
    _embed,
    _flock,
    _http,
    _inclusive,
    _indexer,
    _ledger,
    _lookup,
    _manual_start,
    _mcp,
    _openlibrary,
    _paths,
    _photos,
    _pictos,
    _quiz,
    _render,
    _sessions,
    _state,
    _state_json,
    _widen,
)

NOW = [0.0]


class Clock(dt.datetime):
    """The time of the step."""

    @classmethod
    def now(cls, tz: dt.tzinfo | None = None) -> dt.datetime:
        return cls.fromtimestamp(NOW[0], tz)


for name, module in list(sys.modules.items()):
    if name.startswith("book_guard.") and hasattr(module, "datetime"):
        module.datetime = Clock
time.time = lambda: NOW[0]
paths = replace(_paths.paths(), key_file=Path(job["key"]))


def rows(entries: object) -> list[object]:
    """The names of ledger rows."""
    return [entry and entry.entry_id for entry in entries]


def register(step: dict) -> object:
    """Registers a book."""
    info = _openlibrary.BookInfo(
        step["title"], step["author"], step["pages"], step["isbn"]
    )
    chapters = step["chapters"]
    made = _books.register(
        paths,
        info,
        chapters=None
        if chapters is None
        else tuple(_books.Chapter(at, title) for at, title in chapters),
    )
    return [made.label, made.pages, len(made.chapters)]


def switch(step: dict) -> object:
    """Changes the book."""
    at = step["at"] and dt.datetime.fromisoformat(step["at"])
    with _flock.exclusive(paths):
        return _books.switch(paths, step["isbn"], at=at).registered_at.isoformat()


def read(step: dict) -> object:
    """Takes in a read from the app."""
    said = _ebook_sessions.record(paths, step["request"])
    return [said.ok, said.code, said.data]


def credit(_: dict) -> object:
    """Credits the reads."""
    return rows(_ebook_credit.credit_reads(paths))


def verdict(step: dict) -> object:
    """Writes the verdict on the newest paper session."""
    paths.photos.parent.mkdir(parents=True, exist_ok=True)
    paths.photos.write_text(json.dumps(step["photos"]), encoding="utf-8")
    ledger = _ledger.load(paths.ledger, paths.key_file)
    found = _sessions.build_sessions(_photos.usable_pages(_photos.load(paths.photos)))
    with _flock.exclusive(paths):
        row = _quiz.record_verdict(
            paths,
            _books.book_at(ledger, found[-1].end.taken),
            found[-1],
            _quiz.Verdict(**{**step["verdict"], "missing": tuple(step["missing"])}),
            step["summary"],
        )
    return rows([row])


def state(_: dict) -> object:
    """The snapshot, as the app and the lock see it."""
    snap = _state.snapshot(paths)
    return [
        snap.today.isoformat(),
        snap.book and snap.book.isbn,
        snap.open_start and snap.open_start.sha,
        snap.escaped_today,
        snap.escapes_left,
        snap.locked,
        snap.reason,
        [
            [
                view.session.session_id,
                view.status,
                view.book and view.book.isbn,
                view.session.minutes,
                [row.entry_id for row in view.verdicts],
                view.last_verdict and view.last_verdict.entry_id,
            ]
            for view in snap.sessions
        ],
    ]


def text(_: dict) -> object:
    """What each surface shows of the snapshot."""
    snap = _state.snapshot(paths)
    return [
        _render.status_lines(snap, recent=3),
        _pictos.text_lines(snap, recent=5),
        _pictos.toast_body(snap),
        _pictos.toast_icon(snap),
        [_pictos.session_text(view) for view in snap.sessions],
        snap.book and _pictos.book_line(snap.book),
    ]


def state_json(_: dict) -> object:
    """The state for the app, with the order of its keys."""
    return json.dumps(_state_json.to_json(paths, _state.snapshot(paths)))


def escape(step: dict) -> object:
    """Skips the lock of the day, or takes that back."""
    day = dt.datetime.fromtimestamp(NOW[0]).date().isoformat()
    row = _ledger.Entry(f"{step['kind']}:{day}", step["kind"], day)
    return _ledger.append(paths.ledger, paths.key_file, row)


PAGES: dict[str, str] = {}
ASKED: list[str] = []


def page(url: str) -> bytes | None:
    """The page of a catalogue, as the step has it."""
    ASKED.append(url)
    body = PAGES.get(url)
    if body == "down":
        raise _http.UnavailableError(url)
    return None if body is None else body.encode()


def open_library(path: str) -> object:
    """A page of Open Library."""
    body = page(f"https://openlibrary.org{path}")
    if body is None:
        missing = OSError("404")
        missing.code = 404
        raise missing
    return json.loads(body)


_http.get = lambda host, path: page(f"https://{host}{path}")
_openlibrary._get = open_library
_lookup.lookup_book.__kwdefaults__.update(clock=lambda: NOW[0], sleep=lambda _: None)


def request(step: dict) -> object:
    """Answers a request of the app."""
    PAGES.clear()
    PAGES.update(step.get("pages", {}))
    ASKED.clear()
    wanted = step["request"]
    said = _app_handlers.HANDLERS[wanted["type"]](paths, wanted)
    reply = {"id": "x", "ok": said.ok, "code": said.code}
    if said.passed is not None:
        reply["passed"] = said.passed
    if said.data is not None:
        reply["data"] = said.data
    return [reply, *ASKED]


def by_hand(step: dict) -> object:
    """A correction on the command line."""
    times = [
        step[name] and dt.datetime.fromisoformat(step[name]) for name in ("at", "end")
    ]
    try:
        if step["page"] is None:
            return _widen.widen(paths, step["session"], *times, step["reason"])
        return _manual_start.start(
            paths, page=step["page"], at=times[0], reason=step["reason"]
        )
    except ValueError as exc:
        logging.warning("refused: %s", exc)
        return str(exc)


def accept(step: dict) -> object:
    """A session credited on the command line."""
    try:
        made = _accept.accept(
            paths, step["session"], step["reason"], ignore_floor=step["floor"]
        )
    except ValueError as exc:
        logging.warning("refused: %s", exc)
        return str(exc)
    return rows([made])


class Words:
    """A model whose vectors say which words a text has."""

    def embed(self, texts: list[str], batch_size: int = 0) -> object:
        """A vector for each text."""
        for one in texts:
            vector = np.zeros(64, dtype=np.float32)
            for word in one.split():
                vector[sum(map(ord, word)) % 64] += 1
            yield vector


_embed._embedder = lambda _: Words()


def index(_: dict) -> object:
    """Takes in the book files."""
    return [_indexer.mark_queued(paths), _indexer.run_index(paths)]


def refresh(step: dict) -> object:
    """Makes the page map; what it was made of has times in it."""
    asked: list[int] = []
    made = _ebook.refresh(
        paths, later=(lambda: asked.append(1)) if step["later"] else None
    )
    file = _ebook.map_file(paths, step["isbn"])
    shown = json.loads(file.read_text()) if file.exists() else {}
    shown.pop("inputs", None)
    return [made, len(asked), shown, file.with_suffix(".refused").exists()]


def put(step: dict) -> None:
    """Writes a file."""
    file = Path(job["root"]) / step["name"]
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(step["text"], encoding="utf-8", newline="")


def served(text: str) -> str:
    """The text with U+FFFD for what takes two units, as Dart keeps it."""
    return "".join("\ufffd" if ord(sign) > 0xFFFF else sign for sign in text)


def spans(step: dict) -> object:
    """What of the book each session covers."""
    found = _sessions.build_sessions(_photos.usable_pages(_photos.load(paths.photos)))
    said = [_anchor.find_span(paths, step["isbn"], one) for one in found]
    return [[served(one.text), one.reason, list(one.scores)] for one in said]


def cli(step: dict) -> object:
    """A command line: its exit code and its output."""
    out = io.StringIO()
    with redirect_stdout(out):
        try:
            code = _cli.main(step["argv"])
        except SystemExit as exc:
            logging.warning("the command ended with %s", exc.code)
            code = exc.code
    return [code if isinstance(code, int) else 1, out.getvalue()]


def tools(_: dict) -> object:
    """What the server says about its tools."""
    return [
        [
            tool.name,
            tool.title,
            tool.annotations.read_only_hint,
            tool.input_schema.get("required", []),
            {
                name: kind["type"]
                for name, kind in tool.input_schema["properties"].items()
            },
        ]
        for tool in asyncio.run(_mcp.mcp.list_tools())
    ]


SANDBOX = _paths.paths
for name, module in list(sys.modules.items()):
    if name.startswith("book_guard.") and getattr(module, "paths", None) is SANDBOX:
        module.paths = lambda: paths

STEPS = {
    "cli": cli,
    "tools": tools,
    "tool": lambda step: getattr(_mcp, step["name"])(**step["given"]),
    "accept": accept,
    "backfill": lambda step: rows(_inclusive.backfill(paths, dry_run=step["dry"])),
    "index": index,
    "put": put,
    "refresh": refresh,
    "spans": spans,
    "request": request,
    "by_hand": by_hand,
    "state": state,
    "text": text,
    "json": state_json,
    "escape": escape,
    "register": register,
    "switch": switch,
    "read": read,
    "credit": credit,
    "verdict": verdict,
    "regrant": lambda _: rows(_bonus.regrant(paths)),
    "auto": lambda _: rows([_autogrant.auto_grant(paths)]),
}
out = []
for step in job["steps"]:
    NOW[0] = dt.datetime.fromisoformat(step["now"]).timestamp()
    out.append(STEPS[step["do"]](step))
print(json.dumps(out))
