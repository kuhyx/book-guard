# Copyright (c) 2026 Krzysztof Rudnicki. MIT License.
"""The phone's prompt is generated from the PC's: fail when it drifts."""

from __future__ import annotations

from typing import TYPE_CHECKING

from scripts import phone_prompt

if TYPE_CHECKING:
    from pathlib import Path

    import pytest


def test_generated_files_are_current() -> None:
    assert phone_prompt.DART.read_text(encoding="utf-8") == phone_prompt.dart()
    assert phone_prompt.FIXTURE.read_text(encoding="utf-8") == phone_prompt.fixture()


def test_phone_is_never_asked_for_prose() -> None:
    for case in phone_prompt.CASES.values():
        prompt = phone_prompt.phone_prompt(case)
        assert prompt.endswith(phone_prompt.PHONE_ANSWER)
        assert '"missing"' not in prompt
        assert '"feedback"' not in prompt


def test_main_writes_both(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(phone_prompt, "DART", tmp_path / "gen.dart")
    monkeypatch.setattr(phone_prompt, "FIXTURE", tmp_path / "goldens.json")
    phone_prompt.main()
    assert (tmp_path / "gen.dart").read_text(encoding="utf-8") == phone_prompt.dart()
    assert (tmp_path / "goldens.json").exists()
