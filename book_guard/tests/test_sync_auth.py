# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The sync sign-in: our own session, else one made from a sibling app's."""

from __future__ import annotations

from datetime import UTC, datetime
import json
import os
from typing import TYPE_CHECKING

from crdt_sync import FileCredentialStore, FirebaseAuthError, FirebaseCredentials
import pytest

from book_guard import _sync_auth

if TYPE_CHECKING:
    from pathlib import Path

LATER = datetime(2099, 1, 1, tzinfo=UTC)


def _session(root: Path, app: str, token: str, *, age: int = 0) -> Path:
    """A session file of ``app``; a greater ``age`` is an older file."""
    file = root / app / _sync_auth.CACHE_NAME
    FileCredentialStore(file).save(FirebaseCredentials("id", token, LATER))
    os.utime(file, (1_000_000 - age, 1_000_000 - age))
    return file


def _fresh(token: str) -> FirebaseCredentials:
    return FirebaseCredentials("fresh-id", f"fresh-{token}", LATER)


def _client(app: str, *, timeout_seconds: float) -> str:
    return f"client of {app} ({timeout_seconds:g} s)"


def test_our_own_session_is_used_as_it_is(tmp_path: Path) -> None:
    _session(tmp_path, _sync_auth.APP, "ours")
    _session(tmp_path, "diet_guard", "theirs")

    def never(_token: str) -> FirebaseCredentials:
        msg = "a PC with a session asks no sibling"
        raise AssertionError(msg)

    got = _sync_auth.connect(root=tmp_path, exchange=never, client_for=_client)
    assert got == "client of book_guard (10 s)"


def test_a_new_pc_makes_its_session_from_the_newest_sibling(
    tmp_path: Path, caplog: pytest.LogCaptureFixture
) -> None:
    _session(tmp_path, "diet_guard", "old", age=50)
    donor = _session(tmp_path, "leetcode_guard", "new", age=1)
    before = donor.read_bytes()
    asked: list[str] = []

    def exchange(token: str) -> FirebaseCredentials:
        asked.append(token)
        return _fresh(token)

    got = _sync_auth.connect(root=tmp_path, exchange=exchange, client_for=_client)
    assert got == "client of book_guard (10 s)"
    assert asked == ["new"]
    ours = tmp_path / _sync_auth.APP / _sync_auth.CACHE_NAME
    assert FileCredentialStore(ours).load() == _fresh("new")
    assert ours.stat().st_mode & 0o777 == 0o600
    assert donor.read_bytes() == before  # a sibling's file is only read
    assert "from the one of leetcode_guard" in caplog.text


def test_a_dead_sibling_is_passed_over(
    tmp_path: Path, caplog: pytest.LogCaptureFixture
) -> None:
    broken = tmp_path / "wake_alarm" / _sync_auth.CACHE_NAME
    broken.parent.mkdir()
    broken.write_text("{", encoding="utf-8")
    os.utime(broken, (2_000_000, 2_000_000))
    _session(tmp_path, "leetcode_guard", "refused", age=1)
    _session(tmp_path, "diet_guard", "good", age=2)

    def exchange(token: str) -> FirebaseCredentials:
        if token == "refused":
            msg = "TOKEN_EXPIRED"
            raise FirebaseAuthError(msg)
        return _fresh(token)

    assert _sync_auth.adopt(tmp_path, exchange) == "diet_guard"
    assert "wake_alarm/firebase_auth.json holds no readable session" in caplog.text
    assert "the session of leetcode_guard was refused: TOKEN_EXPIRED" in caplog.text


def test_at_most_three_siblings_are_asked_then_no_sync(tmp_path: Path) -> None:
    for age in range(5):
        _session(tmp_path, f"app{age}", f"t{age}", age=age)
    asked: list[str] = []

    def refuse(token: str) -> FirebaseCredentials:
        asked.append(token)
        msg = "refused"
        raise FirebaseAuthError(msg)

    def never(*_a: object, **_k: object) -> object:
        msg = "the password sign-in must not be reached"
        raise AssertionError(msg)

    with pytest.raises(FirebaseAuthError, match="no sibling app"):
        _sync_auth.connect(root=tmp_path, exchange=refuse, client_for=never)
    assert asked == ["t0", "t1", "t2"]
    assert not (tmp_path / _sync_auth.APP).exists()


def test_the_default_root_is_the_users_config_folder(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("HOME", str(tmp_path))
    assert _sync_auth.config_root() == tmp_path / ".config"
    _session(tmp_path / ".config", _sync_auth.APP, "ours")
    got = _sync_auth.connect(client_for=_client)
    assert got == "client of book_guard (10 s)"


class _Provider:
    """Stands in for crdt_sync's token provider: no network."""

    keep = True
    seen: tuple[str, str, float] = ("", "", 0.0)

    def __init__(self, api_key: str, store: object, *, timeout_seconds: float) -> None:
        self.api_key, self.store, self.timeout = api_key, store, timeout_seconds

    def id_token(self) -> str:
        held = self.store.load()
        type(self).seen = (self.api_key, held.refresh_token, self.timeout)
        assert held.is_expired_at(datetime.now(tz=UTC))  # so a refresh is forced
        if self.keep:
            self.store.save(_fresh(held.refresh_token))
        else:
            self.store.clear()
        return "fresh-id"


def _config(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    config = tmp_path / "firebase.json"
    body = {
        "apiKey": "KEY",
        "databaseUrl": "https://demo.firebasedatabase.app",
        "projectId": "demo",
        "uid": "u1",
        "email": "demo@example.com",
    }
    config.write_text(json.dumps(body), encoding="utf-8")
    monkeypatch.setattr("crdt_sync.CONFIG_FILE", config)


def test_mint_exchanges_the_refresh_token(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    _config(tmp_path, monkeypatch)
    monkeypatch.setattr(_sync_auth, "FirebaseTokenProvider", _Provider)
    monkeypatch.setattr(_Provider, "keep", True)
    assert _sync_auth.mint("sibling-token") == _fresh("sibling-token")
    assert _Provider.seen == ("KEY", "sibling-token", _sync_auth.TIMEOUT_SECONDS)


def test_mint_with_no_session_after_the_exchange_is_a_refusal(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    _config(tmp_path, monkeypatch)
    monkeypatch.setattr(_sync_auth, "FirebaseTokenProvider", _Provider)
    monkeypatch.setattr(_Provider, "keep", False)
    with pytest.raises(FirebaseAuthError, match="kept no session"):
        _sync_auth.mint("sibling-token")
