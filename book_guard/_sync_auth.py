# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The Firebase sign-in of the ledger sync.

The sync account takes a Google sign-in only: the password that
``~/.config/crdt-sync`` holds is refused on every PC. So each app lives on
its session file ``~/.config/<app>/firebase_auth.json``, and book-guard has
none on a new PC. Its first sync makes one from a sibling app's session (the
same account and project), as screen-locker and leetcode-guard do: the
sibling's refresh token is exchanged for a session of our own. A sibling's
file is read, never written.
"""

from __future__ import annotations

from datetime import UTC, datetime
import logging
from pathlib import Path
from typing import TYPE_CHECKING, Final

import crdt_sync
from crdt_sync import (
    FileCredentialStore,
    FirebaseAuthError,
    FirebaseConfig,
    FirebaseCredentials,
    FirebaseTokenProvider,
    MemoryCredentialStore,
    firebase_client_for,
)

if TYPE_CHECKING:
    from collections.abc import Callable

    from crdt_sync import RemoteStore

_logger: Final = logging.getLogger(__name__)

APP: Final = "book_guard"
CACHE_NAME: Final = "firebase_auth.json"
TIMEOUT_SECONDS: Final = 10.0
_MAX_DONORS: Final = 3
"""Siblings asked in one run: a PC with no live session must not ask twenty."""
_LONG_AGO: Final = datetime(1970, 1, 1, tzinfo=UTC)


def config_root() -> Path:
    """Where crdt_sync keeps every app's session file."""
    return Path.home() / ".config"


def mint(refresh_token: str) -> FirebaseCredentials:
    """A session of our own from a sibling's refresh token.

    Raises:
        ConfigError: The shared config is unusable.
        FirebaseAuthError: The token is refused.
    """
    store = MemoryCredentialStore(
        FirebaseCredentials(
            id_token="", refresh_token=refresh_token, expires_at=_LONG_AGO
        )
    )
    config = FirebaseConfig.load(crdt_sync.CONFIG_FILE)
    FirebaseTokenProvider(
        config.api_key, store, timeout_seconds=TIMEOUT_SECONDS
    ).id_token()
    fresh = store.load()
    if fresh is None:
        msg = "the token provider kept no session after the exchange"
        raise FirebaseAuthError(msg)
    return fresh


def adopt(root: Path, exchange: Callable[[str], FirebaseCredentials]) -> str | None:
    """Make our session file from a sibling's; its name, or ``None`` when none works."""
    donors = sorted(
        (p for p in root.glob(f"*/{CACHE_NAME}") if p.parent.name != APP),
        key=lambda p: p.stat().st_mtime,
        reverse=True,
    )
    for cache in donors[:_MAX_DONORS]:
        borrowed = FileCredentialStore(cache).load()
        if borrowed is None:
            _logger.warning("%s holds no readable session", cache)
            continue
        try:
            fresh = exchange(borrowed.refresh_token)
        except FirebaseAuthError as exc:
            _logger.warning("the session of %s was refused: %s", cache.parent.name, exc)
            continue
        FileCredentialStore(root / APP / CACHE_NAME).save(fresh)
        return cache.parent.name
    return None


def connect(
    *,
    root: Path | None = None,
    exchange: Callable[[str], FirebaseCredentials] = mint,
    client_for: Callable[..., RemoteStore] = firebase_client_for,
) -> RemoteStore:
    """The signed-in client; a missing session is made from a sibling's first.

    The password sign-in of ``firebase_client_for`` is never reached: with no
    session of ours and no sibling's, this raises before any call to it.

    Raises:
        ConfigError: The shared config is unusable.
        FirebaseAuthError: No session of ours and no sibling's works.
    """
    home = config_root() if root is None else root
    if FileCredentialStore(home / APP / CACHE_NAME).load() is None:
        donor = adopt(home, exchange)
        if donor is None:
            msg = f"no session for {APP} and no sibling app under {home} has a live one"
            raise FirebaseAuthError(msg)
        _logger.warning("made the session of %s from the one of %s", APP, donor)
    return client_for(APP, timeout_seconds=TIMEOUT_SECONDS)
