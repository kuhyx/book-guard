# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The production lock must be able to probe the X grab (python-xlib installed).

2026-12-05: perf.slow "tk.mainloop" (1228 ms). gatelock asks X whether another
client holds the global grab (``_grabprobe``) before Tk's blocking
``grab -global``, but only when python-xlib is importable. book-guard depended
on bare gatelock, so the production interpreter had no python-xlib and every
200 ms retry blocked the loop for about 1 s. Measured on Xvfb with a foreign
grab held: 7 blocked calls, 1.06 s worst loop gap without python-xlib; no
blocked call and 0.06 s with it.
"""

from __future__ import annotations

from pathlib import Path
import re
import tomllib

REPO = Path(__file__).resolve().parents[2]


def test_gatelock_is_installed_with_the_randr_extra() -> None:
    """python-xlib arrives through gatelock's ``randr`` extra, pinned here."""
    pyproject = tomllib.loads((REPO / "pyproject.toml").read_text(encoding="utf-8"))
    gatelock = [
        dep
        for dep in pyproject["project"]["dependencies"]
        if dep.startswith("gatelock")
    ]
    assert len(gatelock) == 1
    assert gatelock[0].startswith("gatelock[randr] @ git+")
    tag = re.search(
        r"@gatelock-v(\d+)\.(\d+)\.(\d+)#subdirectory=gatelock$", gatelock[0]
    )
    assert tag is not None
    assert tuple(map(int, tag.groups())) >= (0, 18, 4)


def test_installer_checks_the_xlib_import() -> None:
    """install.sh fails loudly when python-xlib is missing from the system python."""
    installer = (REPO / "install.sh").read_text(encoding="utf-8")
    assert "Xlib.display" in installer
