"""Summarises lead and engineer usage for the /cost command."""

from __future__ import annotations

import json
from datetime import datetime

import engineers
from config import USAGE_FILE


def _local_date(iso: str | None) -> str | None:
    """Convert an ISO timestamp to a local YYYY-MM-DD date, or None if it can't be parsed."""
    if not iso:
        return None
    try:
        return datetime.fromisoformat(iso).astimezone().date().isoformat()
    except ValueError:
        return None


def lead_turns(day: str) -> list[dict]:
    """Lead turns recorded in usage.jsonl on a given local date."""
    turns = []
    if USAGE_FILE.exists():
        for line in USAGE_FILE.read_text(encoding="utf-8").splitlines():
            try:
                record = json.loads(line)
            except json.JSONDecodeError:
                continue
            if _local_date(record.get("ts")) == day:
                turns.append(record)
    return turns


def engineer_runs(day: str) -> list[dict]:
    """Engineer runs that finished on a given local date."""
    return [s for s in engineers.read_all() if _local_date(s.get("finished_at")) == day]


def _money(value: float) -> str:
    """Format a dollar amount."""
    return f"${value:.2f}"


def summary(day: str | None = None) -> str:
    """Human-readable cost summary for one day (today by default)."""
    day = day or datetime.now().astimezone().date().isoformat()
    turns = lead_turns(day)
    runs = engineer_runs(day)

    lead_cost = sum(t.get("cost_usd") or 0 for t in turns)
    eng_cost = sum(r.get("cost_usd") or 0 for r in runs)
    lines = [f"📊 {day} 用量（API 價格換算的估計值）"]

    lines.append(f"lead：{len(turns)} 輪，{_money(lead_cost)}")
    by_kind: dict[str, list[float]] = {}
    for t in turns:
        by_kind.setdefault(t.get("kind") or "?", []).append(t.get("cost_usd") or 0)
    for kind, costs in sorted(by_kind.items(), key=lambda kv: -sum(kv[1])):
        lines.append(f"  · {kind}：{len(costs)} 輪，{_money(sum(costs))}")
    if turns:
        biggest = max(turns, key=lambda t: t.get("cost_usd") or 0)
        lines.append(f"  最貴的一輪：{_money(biggest.get('cost_usd') or 0)}"
                     f"（{biggest.get('kind')}，session 第 {biggest.get('session_turn')} 輪）")

    lines.append(f"engineer：{len(runs)} 次，{_money(eng_cost)}")
    for r in sorted(runs, key=lambda r: -(r.get("cost_usd") or 0))[:5]:
        lines.append(f"  · {r['id']} 第 {r.get('round')} 輪（{r.get('model')}）："
                     f"{_money(r.get('cost_usd') or 0)}，{r.get('state')}")

    lines.append(f"合計：{_money(lead_cost + eng_cost)}")
    return "\n".join(lines)
