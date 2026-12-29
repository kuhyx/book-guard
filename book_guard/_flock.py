# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""One writer at a time across every book-guard process.

The path unit, the fallback timer and the lock window's poll can all run a
pass at once, and each pass is read-modify-write on the photo cache and the
ledger -- plus a paid vision call per photo. An exclusive ``flock`` on one
file in the data dir serialises whole passes; the kernel drops it if the
holder dies, so it can never go stale.
"""

from __future__ import annotations

from contextlib import contextmanager
import errno
import fcntl
import logging
import os
import signal
from typing import TYPE_CHECKING, Final

if TYPE_CHECKING:
    from collections.abc import Iterator
    from pathlib import Path

    from book_guard._paths import Paths

_logger: Final = logging.getLogger(__name__)


@contextmanager
def exclusive(paths: Paths) -> Iterator[None]:
    """Hold the book-guard write lock for the duration of the block."""
    paths.data_dir.mkdir(parents=True, exist_ok=True)
    with (paths.data_dir / "write.lock").open("w") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


@contextmanager
def try_exclusive(paths: Paths, name: str) -> Iterator[bool]:
    """Try to become the one ``name`` run (grade, index); yields whether it did.

    Never waits: a second run sees ``False`` at once and leaves the work to
    the holder, unlike :func:`exclusive`, which queues writers.
    """
    paths.data_dir.mkdir(parents=True, exist_ok=True)
    with (paths.data_dir / f"{name}.lock").open("w") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            _logger.warning("%s.lock is held: another %s run is going", name, name)
            yield False
            return
        try:
            yield True
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


def being_written(path: Path) -> bool:
    """Whether any process still has ``path`` open for writing (an upload).

    Asks the kernel, not the clock: it refuses a read lease on a file that a
    writer holds open, so an upload that stalls on a bad connection still
    counts, and a finished one is free at once. Where no lease can be asked
    for (the file is gone, another owner, another filesystem) it says no.
    """
    try:
        fd = os.open(path, os.O_RDONLY)
        try:
            # A writer that opens the file meanwhile makes the kernel signal
            # the lease holder; the default SIGIO would kill this process.
            fcntl.fcntl(fd, fcntl.F_SETSIG, signal.SIGURG)
            fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_RDLCK)
        finally:
            os.close(fd)  # drops the lease
    except OSError as exc:
        if exc.errno == errno.EAGAIN:  # the kernel's "a writer has it open"
            return True
        _logger.warning("cannot tell if %s is still uploading (%s)", path.name, exc)
    return False
