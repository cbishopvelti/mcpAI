"""Counts what the LLM does in a match, because each of its steps makes it read the whole chat again."""

from __future__ import annotations

import time
from collections import Counter
from collections.abc import Iterator
from contextlib import contextmanager
from typing import Any

# A client starts the calls of one step within moments of each other. An LLM takes longer to decide on the next step.
SAME_STEP_SECONDS = 0.5


class Tally:
    def __init__(self) -> None:
        self.calls: Counter[str] = Counter()
        self.steps = 0
        self.empty_waits = 0
        self._running = 0
        self._last_activity = float("-inf")

    def export(self) -> dict[str, Any]:
        return {"calls": dict(self.calls), "steps": self.steps, "empty_waits": self.empty_waits}

    def restore(self, state: dict[str, Any]) -> None:
        self.calls = Counter(state.get("calls") or {})
        self.steps = state.get("steps", 0)
        self.empty_waits = state.get("empty_waits", 0)

    @contextmanager
    def count(self, tool: str) -> Iterator[None]:
        if not self._running and time.monotonic() - self._last_activity > SAME_STEP_SECONDS:
            self.steps += 1
        self.calls[tool] += 1
        self._running += 1
        try:
            yield
        finally:
            self._running -= 1
            self._last_activity = time.monotonic()

    def describe(self) -> dict[str, Any]:
        """Its `steps` are an estimate, from the pauses between the calls."""
        return {"steps": self.steps, "waits_without_news": self.empty_waits, "calls": dict(self.calls.most_common())}
