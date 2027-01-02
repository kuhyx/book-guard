"""The prompts, flags and answers of the Python grader, for the Dart tests."""

import json
import logging
import sys
from types import SimpleNamespace as Thing

from book_guard import _claude, _local, _prompt, _quiz, _votes

job = json.load(sys.stdin)


def photo(row: dict | None) -> Thing | None:
    """A photo as the prompt reads it."""
    return row and Thing(**row)


def prompt(case: dict) -> str:
    """The prompt of one case."""
    start, check, end = (photo(case[name]) for name in ("start", "check", "end"))
    session = Thing(
        start=start,
        check=check,
        end=end,
        pages=case["pages"],
        estimated=case["ebook"],
        evidence=[
            p
            for p in (start, check, end)
            if p is not None and p.name != "manual-start" and not case["ebook"]
        ],
    )
    book = case["book"] and Thing(**case["book"])
    context = _prompt.Context(span=case["span"], checklist=tuple(case["checklist"]))
    return _prompt.build_prompt(book, session, case["summary"], context)


def answer(text: str) -> object:
    """What one answer comes to."""
    try:
        return _claude.parse_answer(text, "claude")
    except _claude.ClaudeUnavailableError as exc:
        logging.getLogger(__name__).warning("refused: %s", exc)
        return str(exc)


def vote(case: dict) -> object:
    """One vote."""
    got = _quiz._vote(case["answer"], case["source"])
    return [got.passed, got.feedback, list(got.missing)]


print(
    json.dumps(
        {
            "system": _prompt.SYSTEM,
            "prompts": [prompt(case) for case in job["prompts"]],
            "reminders": [_prompt.local_reminder(has_text=x) for x in (True, False)],
            "answers": [answer(text) for text in job["answers"]],
            "why": [_claude.why(text) for text in job["outputs"]],
            "votes": [vote(case) for case in job["votes"]],
            "windows": [_local.num_ctx("x" * n, i) for n, i in job["windows"]],
            "tally": [
                [_votes.tally(v, unanimous_fail=u) for u in (True, False)]
                for v in job["tally"]
            ],
        }
    )
)
