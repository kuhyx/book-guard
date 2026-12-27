# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""What the phone made of an answer never reaches the unlock: the PC judges."""

from __future__ import annotations

import json
from typing import TYPE_CHECKING, Any

import pytest

from book_guard import _grading, _ledger
from book_guard._app_handlers import HANDLERS
from book_guard._claude import ClaudeUnavailableError
from book_guard._quiz import Verdict
from book_guard._requests import handle_requests
from book_guard.tests._flow_helpers import quiz_pair, seed_photos

if TYPE_CHECKING:
    from book_guard._paths import Paths

# Everything a phone, or a tampered app, could add to claim a pass.
_CLAIMS: dict[str, Any] = {
    "verdict": "ok",
    "by": "phoneClaude",
    "ok": True,
    "passed": True,
    "code": "passed",
    "ungraded": True,
}


def _send(paths: Paths, kind: str) -> str:
    """Queue a request carrying the claims; the waiting session's id."""
    records = quiz_pair()
    seed_photos(paths, *records)
    sid = f"session:{records[0].sha[:16]}-{records[1].sha[:16]}"
    paths.requests.mkdir(parents=True)
    request = {"id": "req-phone", "type": kind, "session_id": sid, "summary": "x" * 300}
    (paths.requests / "req-phone.json").write_text(json.dumps(request | _CLAIMS))
    return sid


def _rows(paths: Paths) -> list[str]:
    return [row.kind for row in _ledger.load(paths.ledger, paths.key_file).entries]


def _reply(paths: Paths) -> dict[str, Any]:
    reply: dict[str, Any] = json.loads((paths.responses / "req-phone.json").read_text())
    return reply


def test_claims_beside_a_failed_summary_change_nothing(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    _send(bg_paths, "summary")
    monkeypatch.setattr(
        _grading, "grade", lambda *_a, **_k: Verdict(passed=False, feedback="Thin.")
    )
    assert handle_requests(bg_paths, HANDLERS) == 1
    assert _reply(bg_paths) == {
        "id": "req-phone",
        "ok": True,
        "code": "failed",
        "passed": False,
    }
    assert _rows(bg_paths) == ["reject"]


def test_with_no_grader_the_claims_do_not_stand_in(
    bg_paths: Paths, monkeypatch: pytest.MonkeyPatch
) -> None:
    _send(bg_paths, "summary")

    def unreachable(*_a: object, **_k: object) -> Verdict:
        msg = "offline"
        raise ClaudeUnavailableError(msg)

    monkeypatch.setattr(_grading, "grade", unreachable)
    assert handle_requests(bg_paths, HANDLERS) == 0
    assert (bg_paths.requests / "req-phone.json").exists()
    assert not (bg_paths.responses / "req-phone.json").exists()
    assert _rows(bg_paths) == []


@pytest.mark.parametrize("kind", ["phone_grade", "verdict", "grade", "credit", ""])
def test_no_request_type_takes_a_verdict(bg_paths: Paths, kind: str) -> None:
    _send(bg_paths, kind)
    assert handle_requests(bg_paths, HANDLERS) == 1
    assert _reply(bg_paths) == {"id": "req-phone", "ok": False, "code": "unknown_type"}
    assert _rows(bg_paths) == []
