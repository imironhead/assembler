"""Single event queue feeding the lead: user messages and system events."""

from __future__ import annotations

import asyncio
import itertools
from dataclasses import dataclass, field

# Lower number = handled first. User messages always jump ahead of system events.
PRIORITY_USER = 0
PRIORITY_SYSTEM = 1


@dataclass(order=True)
class Event:
    """One thing the lead should react to."""

    priority: int
    seq: int
    kind: str = field(compare=False)        # "user", "engineer", "ci", "heartbeat"
    text: str = field(compare=False)
    key: str | None = field(default=None, compare=False)  # dedupe key, if any


class EventQueue:
    """Priority queue that keeps FIFO order within the same priority."""

    def __init__(self) -> None:
        """Create an empty queue (the asyncio queue itself is created on first use)."""
        self._queue: asyncio.PriorityQueue | None = None
        self._seq = itertools.count()
        self._pending_kinds: dict[str, int] = {}

    def _q(self) -> asyncio.PriorityQueue:
        """Return the asyncio queue, creating it inside the running event loop.

        Creating it lazily avoids binding it to the wrong loop on Python 3.9.
        """
        if self._queue is None:
            self._queue = asyncio.PriorityQueue()
        return self._queue

    def put_user(self, text: str) -> None:
        """Queue a message typed by Ironhead."""
        self._put(PRIORITY_USER, "user", text, None)

    def put_system(self, kind: str, text: str, key: str | None = None) -> None:
        """Queue a system event (engineer finished, CI result, heartbeat)."""
        self._put(PRIORITY_SYSTEM, kind, text, key)

    def requeue(self, event: Event) -> None:
        """Put an event back without changing its position."""
        self._pending_kinds[event.kind] = self._pending_kinds.get(event.kind, 0) + 1
        self._q().put_nowait(event)

    async def get(self) -> Event:
        """Wait for and return the next event."""
        event = await self._q().get()
        self._pending_kinds[event.kind] -= 1
        return event

    def has_pending(self, kind: str) -> bool:
        """Return True if an event of this kind is waiting (used to avoid duplicate heartbeats)."""
        return self._pending_kinds.get(kind, 0) > 0

    def size(self) -> int:
        """Return how many events are waiting."""
        return self._q().qsize()

    def _put(self, priority: int, kind: str, text: str, key: str | None) -> None:
        """Create an event and add it to the queue."""
        event = Event(priority, next(self._seq), kind, text, key)
        self._pending_kinds[kind] = self._pending_kinds.get(kind, 0) + 1
        self._q().put_nowait(event)


queue = EventQueue()
