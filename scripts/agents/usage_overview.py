#!/usr/bin/env python3
"""Unified harness and API cost & token usage overview (#1137).

Aggregates local harness runs (`agentctl`, T3 Code, Claude Code, Codex,
Antigravity ACP) alongside CI / metered API usage (`github-actions`,
`ROUTER_*` decision logs, and explicit API/GCP usage snapshots), clearly
separating subscription-quota harnesses from metered API USD spend.
"""

from __future__ import annotations

import json
import math
import sqlite3
from collections import defaultdict
from contextlib import closing
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Mapping, Sequence

import harness_usage as hu

ROOT = Path(__file__).resolve().parents[2]
FORMATS = ("table", "json", "markdown")
BILLING_MODES = ("subscription-quota", "metered-api", "unknown")
ORCHESTRATOR_WORK_TYPES = frozenset({"orchestration", "triage"})
WORKER_WORK_TYPES = frozenset({
    "research",
    "documentation",
    "review",
    "testing",
    "implementation",
    "refactoring",
    "architecture",
    "security",
})
PROVIDER_ALIASES = {
    "anthropic": "claude",
    "claude-code": "claude",
    "claudeagent": "claude",
    "openai": "codex",
    "agy": "antigravity",
    "acpregistry_mistral_vibe": "vibe",
}
INCLUSIVE_INPUT_PROVIDERS = frozenset({"codex", "openai"})
TOKEN_KEYS = (
    "input_tokens",
    "cached_input_tokens",
    "cache_write_tokens",
    "output_tokens",
    "reasoning_tokens",
    "total_tokens",
)
TOKEN_ALIASES = {
    "input_tokens": "input_tokens",
    "inputTokens": "input_tokens",
    "prompt_tokens": "input_tokens",
    "cached_input_tokens": "cached_input_tokens",
    "cachedInputTokens": "cached_input_tokens",
    "cache_read_tokens": "cached_input_tokens",
    "cache_read_input_tokens": "cached_input_tokens",
    "cache_write_tokens": "cache_write_tokens",
    "cacheCreationTokens": "cache_write_tokens",
    "cache_creation_input_tokens": "cache_write_tokens",
    "cache_write_input_tokens": "cache_write_tokens",
    "output_tokens": "output_tokens",
    "outputTokens": "output_tokens",
    "completion_tokens": "output_tokens",
    "reasoning_tokens": "reasoning_tokens",
    "reasoningTokens": "reasoning_tokens",
    "reasoningOutputTokens": "reasoning_tokens",
    "reasoning_output_tokens": "reasoning_tokens",
    "total_tokens": "total_tokens",
    "totalTokens": "total_tokens",
}
API_SOURCES = frozenset({"github-actions", "router", "typed-decision", "gcp-api", "api", "llm-api"})


@dataclass(frozen=True)
class PricingSpec:
    billing_mode: str = "unknown"
    input_usd_per_1m: float | None = None
    output_usd_per_1m: float | None = None
    cached_input_usd_per_1m: float | None = None


@dataclass(frozen=True)
class UsageEntry:
    record_id: str
    source_category: str  # "harness" | "api"
    source: str
    provider: str
    model: str
    work_type: str
    role: str  # "orchestrator" | "worker" | "unknown"
    billing_mode: str  # "subscription-quota" | "metered-api" | "unknown"
    input_tokens: int = 0
    cached_input_tokens: int = 0
    cache_write_tokens: int = 0
    output_tokens: int = 0
    reasoning_tokens: int = 0
    total_tokens: int = 0
    cost_usd: float | None = None
    cost_source: str = "unknown"  # "subscription" | "recorded" | "estimated" | "unknown"
    recorded_at: str | None = None


def _nonneg_number(value: Any) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if not math.isfinite(value) or value < 0:
        return None
    return float(value)


def _nonneg_int(value: Any) -> int:
    num = _nonneg_number(value)
    return int(round(num)) if num is not None else 0


def _parse_ts(value: Any) -> datetime | None:
    if isinstance(value, str):
        return hu.parse_iso(value)
    num = _nonneg_number(value)
    if num is not None and num > 0:
        seconds = num / 1000.0 if num > 10_000_000_000 else num
        try:
            return datetime.fromtimestamp(seconds, tz=timezone.utc)
        except (OverflowError, OSError, ValueError):
            return None
    return None


def _within_since(ts: datetime | None, since: datetime | None) -> bool:
    if since is None:
        return True
    if ts is None:
        return False
    bound = since if since.tzinfo else since.replace(tzinfo=timezone.utc)
    return ts >= bound


def _clean_text(value: Any, default: str = "unknown") -> str:
    if isinstance(value, str) and value.strip():
        return value.strip()
    return default


def _extract_tokens(raw: Mapping[str, Any] | None, *, provider: str = "") -> dict[str, int]:
    tokens = {key: 0 for key in TOKEN_KEYS}
    if not isinstance(raw, Mapping):
        return tokens
    for alias, target in TOKEN_ALIASES.items():
        if alias in raw:
            val = _nonneg_int(raw.get(alias))
            if val > 0 and tokens[target] == 0:
                tokens[target] = val
    if tokens["total_tokens"] == 0:
        if provider.casefold() in INCLUSIVE_INPUT_PROVIDERS and tokens["cached_input_tokens"] <= tokens["input_tokens"]:
            prompt_total = tokens["input_tokens"]
        else:
            prompt_total = tokens["input_tokens"] + tokens["cached_input_tokens"]
        computed = prompt_total + tokens["cache_write_tokens"] + tokens["output_tokens"] + tokens["reasoning_tokens"]
        tokens["total_tokens"] = computed
    return tokens


def _classify_role(
    *,
    explicit_role: Any = None,
    work_type: str = "unknown",
    parent_thread_id: Any = None,
    source: str = "",
) -> str:
    if isinstance(explicit_role, str):
        lowered = explicit_role.strip().casefold()
        if any(tok in lowered for tok in ("orchestrat", "coordinat", "supervisor", "triage", "router", "dispatch")):
            return "orchestrator"
        if any(tok in lowered for tok in ("worker", "subagent", "implement", "refactor", "review", "architect", "secur", "test", "doc", "research", "auditor")):
            return "worker"
    wt = work_type.casefold()
    if wt in ORCHESTRATOR_WORK_TYPES:
        return "orchestrator"
    if wt in WORKER_WORK_TYPES:
        return "worker"
    if isinstance(parent_thread_id, str) and parent_thread_id.strip():
        return "worker"
    if source in {"router", "typed-decision"}:
        return "orchestrator"
    if source == "t3-code":
        return "orchestrator"
    return "unknown"


def load_provider_billing(providers_file: Path) -> tuple[dict[str, PricingSpec], dict[tuple[str, str], PricingSpec]]:
    provider_specs: dict[str, PricingSpec] = {}
    model_specs: dict[tuple[str, str], PricingSpec] = {}
    if not providers_file.is_file():
        return provider_specs, model_specs
    try:
        payload = json.loads(providers_file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return provider_specs, model_specs
    providers = payload.get("providers") if isinstance(payload, dict) else None
    if not isinstance(providers, dict):
        return provider_specs, model_specs

    def _spec(node: Mapping[str, Any], base: PricingSpec | None = None) -> PricingSpec:
        mode = node.get("billing_mode")
        if mode not in BILLING_MODES:
            mode = base.billing_mode if base else "unknown"
        in_rate = _nonneg_number(node.get("input_usd_per_1m"))
        out_rate = _nonneg_number(node.get("output_usd_per_1m"))
        cached_rate = _nonneg_number(node.get("cached_input_usd_per_1m"))
        return PricingSpec(
            billing_mode=mode,
            input_usd_per_1m=in_rate if in_rate is not None else (base.input_usd_per_1m if base else None),
            output_usd_per_1m=out_rate if out_rate is not None else (base.output_usd_per_1m if base else None),
            cached_input_usd_per_1m=cached_rate if cached_rate is not None else (base.cached_input_usd_per_1m if base else None),
        )

    for prov_name, prov_data in providers.items():
        if not isinstance(prov_data, dict):
            continue
        p_spec = _spec(prov_data)
        provider_specs[prov_name.casefold()] = p_spec
        models = prov_data.get("models")
        if isinstance(models, dict):
            for model_name, model_data in models.items():
                if isinstance(model_data, dict):
                    model_specs[(prov_name.casefold(), model_name.casefold())] = _spec(model_data, p_spec)
    return provider_specs, model_specs


def _resolve_pricing(
    *,
    provider: str,
    model: str,
    source: str,
    source_category: str,
    explicit_mode: Any,
    inline_pricing: Mapping[str, Any] | None,
    provider_specs: Mapping[str, PricingSpec],
    model_specs: Mapping[tuple[str, str], PricingSpec],
) -> PricingSpec:
    p_key = provider.casefold()
    canonical = PROVIDER_ALIASES.get(p_key, p_key)
    m_key = model.casefold()
    spec = (
        model_specs.get((p_key, m_key))
        or model_specs.get((canonical, m_key))
        or provider_specs.get(p_key)
        or provider_specs.get(canonical)
        or PricingSpec()
    )
    mode = explicit_mode if isinstance(explicit_mode, str) and explicit_mode in BILLING_MODES else spec.billing_mode
    if mode == "unknown":
        if source_category == "api" or source in API_SOURCES:
            mode = "metered-api"
    in_rate = _nonneg_number((inline_pricing or {}).get("input_usd_per_1m"))
    out_rate = _nonneg_number((inline_pricing or {}).get("output_usd_per_1m"))
    cached_rate = _nonneg_number((inline_pricing or {}).get("cached_input_usd_per_1m"))
    return PricingSpec(
        billing_mode=mode,
        input_usd_per_1m=in_rate if in_rate is not None else spec.input_usd_per_1m,
        output_usd_per_1m=out_rate if out_rate is not None else spec.output_usd_per_1m,
        cached_input_usd_per_1m=cached_rate if cached_rate is not None else spec.cached_input_usd_per_1m,
    )


def _compute_cost(
    *,
    tokens: Mapping[str, int],
    provider: str,
    pricing: PricingSpec,
    recorded_cost: float | None,
) -> tuple[str, float | None, str]:
    mode = pricing.billing_mode
    if recorded_cost is not None:
        if mode == "unknown":
            mode = "metered-api" if recorded_cost > 0 else "unknown"
        return mode, round(recorded_cost, 6), "recorded"
    if mode == "subscription-quota":
        return mode, 0.0, "subscription"
    if mode == "metered-api":
        in_rate = pricing.input_usd_per_1m
        out_rate = pricing.output_usd_per_1m
        cached_rate = pricing.cached_input_usd_per_1m if pricing.cached_input_usd_per_1m is not None else in_rate
        in_tok = tokens["input_tokens"]
        cached_tok = tokens["cached_input_tokens"]
        out_tok = tokens["output_tokens"]
        if in_tok + cached_tok + out_tok == 0:
            return mode, None, "unknown"
        need_in = in_tok > 0 and in_rate is None
        need_cached = cached_tok > 0 and cached_rate is None
        need_out = out_tok > 0 and out_rate is None
        if need_in or need_cached or need_out:
            return mode, None, "unknown"
        inclusive = provider.casefold() in INCLUSIVE_INPUT_PROVIDERS
        billable_input = max(0, in_tok - cached_tok) if inclusive else in_tok
        usd = (
            (billable_input * (in_rate or 0.0))
            + (cached_tok * (cached_rate or 0.0))
            + (out_tok * (out_rate or 0.0))
        ) / 1_000_000.0
        return mode, round(usd, 6), "estimated"
    return mode, None, "unknown"


def _build_entry(
    *,
    record_id: str,
    source_category: str,
    source: str,
    provider: Any,
    model: Any,
    work_type: Any = None,
    explicit_role: Any = None,
    parent_thread_id: Any = None,
    raw_usage: Mapping[str, Any] | None = None,
    recorded_cost: Any = None,
    explicit_mode: Any = None,
    inline_pricing: Mapping[str, Any] | None = None,
    recorded_at: str | None = None,
    provider_specs: Mapping[str, PricingSpec],
    model_specs: Mapping[tuple[str, str], PricingSpec],
) -> UsageEntry:
    prov = _clean_text(provider)
    mod = _clean_text(model)
    wt = _clean_text(work_type)
    role = _classify_role(
        explicit_role=explicit_role,
        work_type=wt,
        parent_thread_id=parent_thread_id,
        source=source,
    )
    tokens = _extract_tokens(raw_usage, provider=prov)
    rec_cost = _nonneg_number(recorded_cost)
    if rec_cost is None and isinstance(raw_usage, Mapping):
        rec_cost = _nonneg_number(raw_usage.get("cost_usd"))
    pricing = _resolve_pricing(
        provider=prov,
        model=mod,
        source=source,
        source_category=source_category,
        explicit_mode=explicit_mode,
        inline_pricing=inline_pricing,
        provider_specs=provider_specs,
        model_specs=model_specs,
    )
    mode, cost_usd, cost_source = _compute_cost(
        tokens=tokens,
        provider=prov,
        pricing=pricing,
        recorded_cost=rec_cost,
    )
    return UsageEntry(
        record_id=record_id,
        source_category=source_category,
        source=source,
        provider=prov,
        model=mod,
        work_type=wt,
        role=role,
        billing_mode=mode,
        **tokens,
        cost_usd=cost_usd,
        cost_source=cost_source,
        recorded_at=recorded_at,
    )


def _read_jsonl(path: Path) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return rows
    for line in text.splitlines():
        raw = line.strip()
        if not raw or not raw.startswith("{"):
            continue
        try:
            obj = json.loads(raw)
        except ValueError:
            continue
        if isinstance(obj, dict):
            rows.append(obj)
    return rows


def _read_json_records(path: Path) -> list[dict[str, Any]]:
    try:
        text = path.read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return []
    if not text:
        return []
    try:
        parsed = json.loads(text)
    except ValueError:
        return _read_jsonl(path)
    if isinstance(parsed, dict):
        for key in ("records", "entries", "items", "runs"):
            nested = parsed.get(key)
            if isinstance(nested, list):
                return [item for item in nested if isinstance(item, dict)]
        return [parsed]
    if isinstance(parsed, list):
        return [item for item in parsed if isinstance(item, dict)]
    return []


def _load_agentctl_runs(
    state_dir: Path,
    since: datetime | None,
    provider_specs: Mapping[str, PricingSpec],
    model_specs: Mapping[tuple[str, str], PricingSpec],
) -> tuple[list[UsageEntry], set[str]]:
    entries: list[UsageEntry] = []
    covered_runs: set[str] = set()
    runs_dir = state_dir / "runs"
    if not runs_dir.is_dir():
        return entries, covered_runs

    for result_path in sorted(runs_dir.glob("*/result.json")):
        try:
            data = json.loads(result_path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if not isinstance(data, dict):
            continue
        run_id = _clean_text(data.get("run_id"), result_path.parent.name)
        ts_raw = data.get("completed_at") or data.get("started_at")
        ts = _parse_ts(ts_raw)
        events_path = result_path.with_name("events.jsonl")
        events = _read_jsonl(events_path) if events_path.is_file() else []
        if ts is None:
            for ev in reversed(events):
                if (ev_ts := _parse_ts(ev.get("timestamp"))) is not None:
                    ts = ev_ts
                    ts_raw = ev.get("timestamp")
                    break
        if not _within_since(ts, since):
            continue

        steps = data.get("steps")
        has_attempts = isinstance(steps, list) and any(
            isinstance(s, dict) and (s.get("attempts") or s.get("usage"))
            for s in steps
        )
        top_usage = data.get("usage") if isinstance(data.get("usage"), dict) else {}
        if data.get("status") == "planned" and not has_attempts and not top_usage:
            continue

        covered_runs.add(run_id)
        emitted_for_run = False
        if isinstance(steps, list):
            for idx, step in enumerate(steps):
                if not isinstance(step, dict):
                    continue
                step_id = _clean_text(step.get("id"), f"step-{idx}")
                step_usage = step.get("usage") if isinstance(step.get("usage"), dict) else {}
                attempts = step.get("attempts") if isinstance(step.get("attempts"), list) else []
                if not step_usage and attempts:
                    merged: dict[str, Any] = {}
                    for att in attempts:
                        if isinstance(att, dict) and isinstance(att.get("usage"), dict):
                            for k, v in att["usage"].items():
                                if (num := _nonneg_number(v)) is not None:
                                    merged[k] = merged.get(k, 0) + num
                    step_usage = merged
                step_provider = step.get("provider") or (attempts[-1].get("provider") if attempts and isinstance(attempts[-1], dict) else None) or data.get("provider")
                step_model = step.get("selected_model") or step.get("model") or (attempts[-1].get("selected_model") if attempts and isinstance(attempts[-1], dict) else None) or data.get("model")
                step_wt = step.get("work_type") or data.get("work_type")
                if not step_usage and not step_provider and not step_model:
                    continue
                entries.append(_build_entry(
                    record_id=f"agentctl:{run_id}:{step_id}",
                    source_category="harness",
                    source="agentctl",
                    provider=step_provider,
                    model=step_model,
                    work_type=step_wt,
                    explicit_role=step.get("role"),
                    raw_usage=step_usage,
                    recorded_at=ts_raw if isinstance(ts_raw, str) else None,
                    provider_specs=provider_specs,
                    model_specs=model_specs,
                ))
                emitted_for_run = True

        if not emitted_for_run:
            prov = data.get("provider") or (data.get("providers")[0] if isinstance(data.get("providers"), list) and data.get("providers") else None)
            mod = data.get("model") or (data.get("models")[0] if isinstance(data.get("models"), list) and data.get("models") else None)
            if not top_usage and events:
                ev_usage: dict[str, float] = {}
                for ev in events:
                    if isinstance(ev.get("usage"), dict):
                        for k, v in ev["usage"].items():
                            if (num := _nonneg_number(v)) is not None:
                                ev_usage[k] = ev_usage.get(k, 0) + num
                    if not prov and ev.get("provider"):
                        prov = ev.get("provider")
                    if not mod and ev.get("selected_model"):
                        mod = ev.get("selected_model")
                top_usage = ev_usage
            entries.append(_build_entry(
                record_id=f"agentctl:{run_id}",
                source_category="harness",
                source="agentctl",
                provider=prov,
                model=mod,
                work_type=data.get("work_type"),
                raw_usage=top_usage,
                recorded_at=ts_raw if isinstance(ts_raw, str) else None,
                provider_specs=provider_specs,
                model_specs=model_specs,
            ))
    return entries, covered_runs


def _entry_from_telemetry_row(
    row: Mapping[str, Any],
    *,
    provider_specs: Mapping[str, PricingSpec],
    model_specs: Mapping[tuple[str, str], PricingSpec],
) -> UsageEntry | None:
    rec_id = row.get("record_id")
    if not isinstance(rec_id, str) or not rec_id.strip():
        return None
    source = _clean_text(row.get("source"), "agentctl")
    category = "api" if source in API_SOURCES else "harness"
    usage = row.get("usage") if isinstance(row.get("usage"), Mapping) else row
    return _build_entry(
        record_id=rec_id,
        source_category=category,
        source=source,
        provider=row.get("provider") or row.get("harness"),
        model=row.get("model"),
        work_type=row.get("work_type"),
        explicit_role=row.get("role"),
        parent_thread_id=row.get("parent_thread_id"),
        raw_usage=usage,
        recorded_cost=row.get("cost_usd"),
        explicit_mode=row.get("billing_mode"),
        inline_pricing=row,
        recorded_at=row.get("recorded_at") if isinstance(row.get("recorded_at"), str) else None,
        provider_specs=provider_specs,
        model_specs=model_specs,
    )


def _load_telemetry_store(
    state_dir: Path,
    database: Path | None,
    since: datetime | None,
    covered_agentctl_runs: set[str],
    seen_ids: set[str],
    provider_specs: Mapping[str, PricingSpec],
    model_specs: Mapping[tuple[str, str], PricingSpec],
) -> list[UsageEntry]:
    entries: list[UsageEntry] = []

    def _maybe_add(row: Mapping[str, Any]) -> None:
        rec_id = row.get("record_id")
        if not isinstance(rec_id, str) or rec_id in seen_ids:
            return
        run_id = row.get("run_id")
        if row.get("source") == "agentctl" and isinstance(run_id, str) and run_id in covered_agentctl_runs:
            return
        ts = _parse_ts(row.get("recorded_at"))
        if not _within_since(ts, since):
            return
        entry = _entry_from_telemetry_row(row, provider_specs=provider_specs, model_specs=model_specs)
        if entry is not None:
            seen_ids.add(rec_id)
            entries.append(entry)

    if database is not None and database.is_file():
        try:
            with closing(sqlite3.connect(f"{database.resolve().as_uri()}?mode=ro", uri=True)) as conn:
                conn.row_factory = sqlite3.Row
                exists = conn.execute(
                    "SELECT 1 FROM sqlite_master WHERE type='table' AND name='telemetry_runs'"
                ).fetchone()
                if exists:
                    for row in conn.execute("SELECT * FROM telemetry_runs ORDER BY recorded_at"):
                        _maybe_add(dict(row))
        except sqlite3.Error:
            pass

    telemetry_dir = state_dir / "telemetry"
    if telemetry_dir.is_dir():
        for jsonl_path in sorted(telemetry_dir.rglob("*.jsonl")):
            for row in _read_jsonl(jsonl_path):
                _maybe_add(row)
    return entries


def _load_local_transcripts(
    root: Path,
    home: Path | None,
    t3_db: Path | None,
    since: datetime | None,
    seen_ids: set[str],
    provider_specs: Mapping[str, PricingSpec],
    model_specs: Mapping[tuple[str, str], PricingSpec],
) -> list[UsageEntry]:
    entries: list[UsageEntry] = []
    try:
        from telemetry import antigravity, claude_code, codex, t3_code
    except Exception:
        return entries

    extractors: list[tuple[str, Any, dict[str, Any]]] = [
        ("t3", t3_code, {"root": root, "home": home, "since": since, "t3_db": t3_db}),
        ("claude", claude_code, {"root": root, "home": home, "since": since}),
        ("codex", codex, {"root": root, "home": home, "since": since}),
        ("antigravity", antigravity, {"root": root, "home": home, "since": since}),
    ]
    for _name, mod, kwargs in extractors:
        try:
            records = mod.extract(**kwargs)
        except Exception:
            continue
        for row in records:
            if not isinstance(row, Mapping):
                continue
            rec_id = row.get("record_id")
            if not isinstance(rec_id, str) or rec_id in seen_ids:
                continue
            entry = _entry_from_telemetry_row(row, provider_specs=provider_specs, model_specs=model_specs)
            if entry is not None:
                seen_ids.add(rec_id)
                entries.append(entry)
    return entries


def _load_router_logs(
    state_dir: Path,
    router_log_paths: Sequence[Path],
    since: datetime | None,
    seen_ids: set[str],
    provider_specs: Mapping[str, PricingSpec],
    model_specs: Mapping[tuple[str, str], PricingSpec],
) -> list[UsageEntry]:
    candidates: list[Path] = list(router_log_paths)
    if not candidates:
        for name in ("router-decisions.jsonl", "router_decisions.jsonl", "router.jsonl"):
            candidate = state_dir / name
            if candidate.is_file():
                candidates.append(candidate)

    entries: list[UsageEntry] = []
    for path in candidates:
        if not path.is_file():
            continue
        for idx, row in enumerate(_read_json_records(path)):
            ts_raw = row.get("recorded_at") or row.get("timestamp")
            if not _within_since(_parse_ts(ts_raw), since):
                continue
            rec_id = _clean_text(row.get("record_id") or row.get("request_id"), f"router:{path.name}:{idx}")
            if rec_id in seen_ids:
                continue
            seen_ids.add(rec_id)
            usage = row.get("usage") if isinstance(row.get("usage"), Mapping) else row
            entries.append(_build_entry(
                record_id=rec_id,
                source_category="api",
                source="router",
                provider=row.get("router_provider") or row.get("engine") or row.get("provider") or "typed-decision",
                model=row.get("router_model") or row.get("model") or "router",
                work_type=row.get("work_type") or "orchestration",
                explicit_role=row.get("role") or "orchestrator",
                raw_usage=usage,
                recorded_cost=row.get("cost_usd"),
                explicit_mode=row.get("billing_mode") or "metered-api",
                inline_pricing=row,
                recorded_at=ts_raw if isinstance(ts_raw, str) else None,
                provider_specs=provider_specs,
                model_specs=model_specs,
            ))
    return entries


def _load_api_usage_files(
    state_dir: Path,
    api_usage_paths: Sequence[Path],
    since: datetime | None,
    seen_ids: set[str],
    provider_specs: Mapping[str, PricingSpec],
    model_specs: Mapping[tuple[str, str], PricingSpec],
) -> list[UsageEntry]:
    candidates: list[Path] = list(api_usage_paths)
    if not candidates:
        for name in ("api-usage.json", "api-usage.jsonl", "api_usage.jsonl", "ci-usage.jsonl"):
            candidate = state_dir / name
            if candidate.is_file():
                candidates.append(candidate)

    entries: list[UsageEntry] = []
    for path in candidates:
        if not path.is_file():
            continue
        for idx, row in enumerate(_read_json_records(path)):
            ts_raw = row.get("recorded_at") or row.get("timestamp")
            if not _within_since(_parse_ts(ts_raw), since):
                continue
            rec_id = _clean_text(row.get("record_id") or row.get("id"), f"api:{path.name}:{idx}")
            if rec_id in seen_ids:
                continue
            seen_ids.add(rec_id)
            usage = row.get("usage") if isinstance(row.get("usage"), Mapping) else row
            source = _clean_text(row.get("source"), "api")
            entries.append(_build_entry(
                record_id=rec_id,
                source_category="api",
                source=source,
                provider=row.get("provider"),
                model=row.get("model"),
                work_type=row.get("work_type"),
                explicit_role=row.get("role"),
                raw_usage=usage,
                recorded_cost=row.get("cost_usd"),
                explicit_mode=row.get("billing_mode") or "metered-api",
                inline_pricing=row,
                recorded_at=ts_raw if isinstance(ts_raw, str) else None,
                provider_specs=provider_specs,
                model_specs=model_specs,
            ))
    return entries


def _empty_tokens() -> dict[str, int]:
    return {key: 0 for key in TOKEN_KEYS}


def _aggregate_group(entries: list[UsageEntry]) -> dict[str, Any]:
    tokens = _empty_tokens()
    known_cost = 0.0
    recorded_cost = 0.0
    estimated_cost = 0.0
    unknown_cost_entries = 0
    for item in entries:
        for key in TOKEN_KEYS:
            tokens[key] += getattr(item, key)
        if item.cost_usd is None:
            unknown_cost_entries += 1
        else:
            known_cost += item.cost_usd
            if item.cost_source == "recorded":
                recorded_cost += item.cost_usd
            elif item.cost_source == "estimated":
                estimated_cost += item.cost_usd
    return {
        "entries": len(entries),
        "tokens": tokens,
        "cost_usd": round(known_cost, 6) if (entries and unknown_cost_entries < len(entries)) else (0.0 if not entries else None),
        "known_cost_usd": round(known_cost, 6),
        "recorded_cost_usd": round(recorded_cost, 6),
        "estimated_cost_usd": round(estimated_cost, 6),
        "unknown_pricing_entries": unknown_cost_entries,
        "billing_modes": sorted({item.billing_mode for item in entries}),
    }


def _group_rows(
    entries: list[UsageEntry],
    key_fn: Any,
    fields_fn: Any,
) -> list[dict[str, Any]]:
    grouped: dict[Any, list[UsageEntry]] = defaultdict(list)
    for item in entries:
        grouped[key_fn(item)].append(item)
    rows: list[dict[str, Any]] = []
    for key, members in grouped.items():
        agg = _aggregate_group(members)
        rows.append({**fields_fn(key, members), **agg})
    rows.sort(key=lambda r: (-r["tokens"]["total_tokens"], -r["entries"], tuple(str(v) for v in r.values())))
    return rows


def collect_usage_overview(
    *,
    root: Path = ROOT,
    state_dir: Path | None = None,
    database: Path | None = None,
    providers_file: Path | None = None,
    home: Path | None = None,
    t3_db: Path | None = None,
    api_usage_paths: Sequence[Path] = (),
    router_log_paths: Sequence[Path] = (),
    since: datetime | None = None,
    include_transcripts: bool = True,
    probe_quota: bool = False,
    quota_snapshots: Mapping[str, hu.HarnessUsageSnapshot] | None = None,
    quota_timeout: float = hu.DEFAULT_TIMEOUT_SECONDS,
    now: datetime | None = None,
) -> dict[str, Any]:
    ref = now or hu.utc_now()
    resolved_state = state_dir or (root / ".agents/state")
    resolved_db = database if database is not None else (resolved_state / "knowledge.sqlite3")
    resolved_providers = providers_file or (root / ".agents/runners/providers.json")

    provider_specs, model_specs = load_provider_billing(resolved_providers)
    seen_ids: set[str] = set()
    entries: list[UsageEntry] = []

    run_entries, covered_runs = _load_agentctl_runs(resolved_state, since, provider_specs, model_specs)
    for item in run_entries:
        seen_ids.add(item.record_id)
    entries.extend(run_entries)

    entries.extend(_load_telemetry_store(
        resolved_state, resolved_db, since, covered_runs, seen_ids, provider_specs, model_specs,
    ))
    if include_transcripts:
        entries.extend(_load_local_transcripts(
            root, home, t3_db, since, seen_ids, provider_specs, model_specs,
        ))
    entries.extend(_load_router_logs(
        resolved_state, router_log_paths, since, seen_ids, provider_specs, model_specs,
    ))
    entries.extend(_load_api_usage_files(
        resolved_state, api_usage_paths, since, seen_ids, provider_specs, model_specs,
    ))

    harness_entries = [item for item in entries if item.source_category == "harness"]
    api_entries = [item for item in entries if item.source_category == "api"]

    sub_entries = [item for item in entries if item.billing_mode == "subscription-quota"]
    metered_entries = [item for item in entries if item.billing_mode == "metered-api"]
    unknown_entries = [item for item in entries if item.billing_mode == "unknown"]

    live_quota: dict[str, Any] = {}
    if quota_snapshots is not None:
        live_quota = {name: snap.to_dict(ref) for name, snap in quota_snapshots.items()}
    elif probe_quota:
        probed = hu.probe_all(
            list(hu.SUPPORTED_PROVIDERS),
            timeout=float(quota_timeout),
            now=ref,
            cache_dir=resolved_state / "quota",
        )
        live_quota = {name: snap.to_dict(ref) for name, snap in probed.items()}

    sub_agg = _aggregate_group(sub_entries)
    sub_agg["metered_cost_usd"] = sub_agg["known_cost_usd"]
    sub_agg["live_quota"] = live_quota

    total_tokens = sum(item.total_tokens for item in entries)
    by_role = _group_rows(
        entries,
        lambda item: item.role,
        lambda key, members: {
            "role": key,
            "token_share": round(sum(m.total_tokens for m in members) / total_tokens, 4) if total_tokens else 0.0,
        },
    )

    return {
        "generated_at": hu.iso_utc(ref),
        "since": hu.iso_utc(since) if since else None,
        "has_data": bool(entries),
        "total_entries": len(entries),
        "sections": {
            "harness": {"has_data": bool(harness_entries), **_aggregate_group(harness_entries)},
            "api": {"has_data": bool(api_entries), **_aggregate_group(api_entries)},
        },
        "billing_summary": {
            "subscription_quota": sub_agg,
            "metered_api": _aggregate_group(metered_entries),
            "unknown": _aggregate_group(unknown_entries),
        },
        "by_source": _group_rows(
            entries,
            lambda item: (item.source_category, item.source),
            lambda key, _: {"source_category": key[0], "source": key[1]},
        ),
        "by_provider_model": _group_rows(
            entries,
            lambda item: (item.source_category, item.provider, item.model, item.billing_mode),
            lambda key, members: {
                "source_category": key[0],
                "provider": key[1],
                "model": key[2],
                "billing_mode": key[3],
                "cost_sources": sorted({m.cost_source for m in members}),
            },
        ),
        "by_role": by_role,
        "by_work_type": _group_rows(
            entries,
            lambda item: item.work_type,
            lambda key, _: {"work_type": key},
        ),
    }


def _fmt_int(value: int) -> str:
    return f"{value:,}"


def _fmt_cost(cost_usd: float | None, billing_mode: str = "unknown", unknown_entries: int = 0) -> str:
    if billing_mode == "subscription-quota":
        if cost_usd and cost_usd > 0:
            return f"${cost_usd:.4f} (sub+extra)"
        return "$0.00 (subscription)"
    if cost_usd is None:
        return "pricing unknown"
    suffix = " (partial)" if unknown_entries > 0 else ""
    return f"${cost_usd:.4f}{suffix}"


def _fmt_group_cost(row: Mapping[str, Any]) -> str:
    modes = row.get("billing_modes") or []
    cost_usd = row.get("cost_usd")
    unknown = int(row.get("unknown_pricing_entries") or 0)
    if modes == ["subscription-quota"]:
        return _fmt_cost(cost_usd, "subscription-quota", unknown)
    if cost_usd is None:
        return "pricing unknown"
    if unknown > 0:
        return f"${cost_usd:.4f} (partial)"
    if "subscription-quota" in modes and cost_usd == 0:
        return "$0.00 (subscription)"
    return f"${cost_usd:.4f}"


def _render_text_table(headers: list[str], rows: list[list[str]]) -> list[str]:
    if not rows:
        return ["  (no data)"]
    widths = [max(len(headers[i]), *(len(row[i]) for row in rows)) for i in range(len(headers))]
    line = lambda cells: "  ".join(cell.ljust(widths[i]) for i, cell in enumerate(cells)).rstrip()
    return [line(headers), line(["-" * w for w in widths]), *(line(row) for row in rows)]


def _render_md_table(headers: list[str], rows: list[list[str]]) -> list[str]:
    if not rows:
        return ["_no data_"]
    out = ["| " + " | ".join(headers) + " |", "| " + " | ".join("---" for _ in headers) + " |"]
    out.extend("| " + " | ".join(row) + " |" for row in rows)
    return out


def render_usage_overview(report: Mapping[str, Any], fmt: str = "table") -> str:
    if fmt == "json":
        return json.dumps(report, indent=2, sort_keys=True)
    if fmt not in FORMATS:
        raise ValueError(f"unknown format {fmt!r}: use {', '.join(FORMATS)}")

    since_note = f" (since {report['since']})" if report.get("since") else " (all recorded)"
    billing = report["billing_summary"]
    sections = report["sections"]

    billing_headers = ["billing_mode", "entries", "input", "cached", "output", "total_tokens", "usd_cost"]
    billing_rows: list[list[str]] = []
    for key, label in (
        ("subscription_quota", "subscription-quota"),
        ("metered_api", "metered-api"),
        ("unknown", "unknown"),
    ):
        bucket = billing[key]
        if bucket["entries"] == 0 and key == "unknown":
            continue
        tok = bucket["tokens"]
        if key == "subscription_quota":
            cost_str = _fmt_cost(bucket["metered_cost_usd"], "subscription-quota", bucket["unknown_pricing_entries"])
        elif bucket["entries"] == 0:
            cost_str = "no data"
        else:
            cost_str = _fmt_cost(bucket["cost_usd"], key, bucket["unknown_pricing_entries"])
        billing_rows.append([
            label,
            str(bucket["entries"]),
            _fmt_int(tok["input_tokens"]),
            _fmt_int(tok["cached_input_tokens"]),
            _fmt_int(tok["output_tokens"]),
            _fmt_int(tok["total_tokens"]),
            cost_str,
        ])

    source_headers = ["category", "source", "entries", "input", "cached", "output", "total_tokens", "usd_cost"]
    source_rows: list[list[str]] = []
    for cat in ("harness", "api"):
        cat_rows = [r for r in report["by_source"] if r["source_category"] == cat]
        if not cat_rows:
            source_rows.append([cat, "no data", "0", "0", "0", "0", "0", "no data"])
            continue
        for row in cat_rows:
            tok = row["tokens"]
            source_rows.append([
                cat,
                row["source"],
                str(row["entries"]),
                _fmt_int(tok["input_tokens"]),
                _fmt_int(tok["cached_input_tokens"]),
                _fmt_int(tok["output_tokens"]),
                _fmt_int(tok["total_tokens"]),
                _fmt_group_cost(row),
            ])

    pm_headers = ["category", "provider", "model", "billing", "entries", "input", "cached", "output", "total_tokens", "usd_cost"]
    pm_rows: list[list[str]] = []
    for row in report["by_provider_model"]:
        tok = row["tokens"]
        pm_rows.append([
            row["source_category"],
            row["provider"],
            row["model"],
            row["billing_mode"],
            str(row["entries"]),
            _fmt_int(tok["input_tokens"]),
            _fmt_int(tok["cached_input_tokens"]),
            _fmt_int(tok["output_tokens"]),
            _fmt_int(tok["total_tokens"]),
            _fmt_cost(row["cost_usd"], row["billing_mode"], row["unknown_pricing_entries"]),
        ])

    role_headers = ["role", "entries", "total_tokens", "share", "usd_cost"]
    role_rows: list[list[str]] = []
    for row in report["by_role"]:
        role_rows.append([
            row["role"],
            str(row["entries"]),
            _fmt_int(row["tokens"]["total_tokens"]),
            f"{row['token_share'] * 100:.1f}%",
            _fmt_group_cost(row),
        ])

    wt_headers = ["work_type", "entries", "total_tokens", "usd_cost"]
    wt_rows: list[list[str]] = []
    for row in report["by_work_type"]:
        wt_rows.append([
            row["work_type"],
            str(row["entries"]),
            _fmt_int(row["tokens"]["total_tokens"]),
            _fmt_group_cost(row),
        ])

    live_quota = billing["subscription_quota"].get("live_quota") or {}
    quota_headers = ["provider", "status", "min_remaining", "windows"]
    quota_rows: list[list[str]] = []
    for prov_name, qdata in sorted(live_quota.items()):
        rem = qdata.get("min_remaining_percent")
        rem_str = f"{rem:.1f}%" if isinstance(rem, (int, float)) else "-"
        win_str = ", ".join(
            f"{w['label']} {w['remaining_percent']:.0f}% left"
            for w in qdata.get("windows", [])
        ) or (qdata.get("error") or "-")
        quota_rows.append([prov_name, str(qdata.get("status", "-")), rem_str, win_str])

    blocks = [
        ("Billing Separation (subscription-quota vs metered-api)", billing_headers, billing_rows),
        (
            f"Sources (harness: {sections['harness']['entries']} entries, api: {sections['api']['entries']} entries)",
            source_headers,
            source_rows,
        ),
        ("Provider & Model Usage", pm_headers, pm_rows),
        ("Role Breakdown (orchestrator vs worker)", role_headers, role_rows),
        ("Work Type Breakdown", wt_headers, wt_rows),
    ]
    if quota_rows:
        blocks.append(("Live Subscription Quota Headroom", quota_headers, quota_rows))

    if fmt == "markdown":
        lines = [f"# Agent Usage & Cost Overview{since_note}"]
        if not report["has_data"]:
            lines.extend(["", "_no data recorded for the selected window_"])
        for title, headers, rows in blocks:
            lines.extend(["", f"## {title}", ""])
            lines.extend(_render_md_table(headers, rows))
        return "\n".join(lines)

    lines = [f"Agent Usage & Cost Overview{since_note}"]
    if not report["has_data"]:
        lines.append("Status: no data recorded for the selected window")
    for title, headers, rows in blocks:
        lines.extend(["", title])
        lines.extend(f"  {row}" if not row.startswith("  ") else row for row in _render_text_table(headers, rows))
    return "\n".join(lines)
