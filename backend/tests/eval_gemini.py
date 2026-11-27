"""Measure the Gemini intent engine on tests/intent_cases.yaml (calls the real API).

    .venv/Scripts/python.exe -X utf8 tests/eval_gemini.py [model[:thinking] ...] [--limit N]

Prints accuracy, the failing cases and latency per model, next to the rule
engine on the same cases. Retries politely on HTTP 429 (free-tier limits).
"""
import os
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import yaml  # noqa: E402

from app import intent_gemini  # noqa: E402  (loads backend/.env)
from app.intent import extract_intent_rule  # noqa: E402
from app.timeutil import resolve_date  # noqa: E402

CASES = yaml.safe_load((Path(__file__).parent / "intent_cases.yaml").read_text(encoding="utf-8"))


def _same(key, want, got: dict) -> bool:
    if key == "date" and want is not None:
        try:   # compare real dates: on a Friday, "saturday" == "tomorrow"
            return resolve_date(want) == resolve_date(got.get("date"))
        except ValueError:
            pass
    return got.get(key) == want


def mismatches(got: dict, expect: dict) -> dict:
    return {k: (v, got.get(k)) for k, v in expect.items() if not _same(k, v, got)}


def run_model(spec: str, cases: list) -> None:
    """spec: "model" or "model:thinking_level"."""
    model, _, level = spec.partition(":")
    os.environ["GEMINI_MODEL"] = model
    if level:
        os.environ["GEMINI_THINKING_LEVEL"] = level
    ok, times, fails, errors = 0, [], [], []
    for c in cases:
        got = None
        for attempt in range(6):
            intent_gemini._paused_until = 0.0  # the eval waits itself; don't skip calls
            try:
                t = time.monotonic()
                got = intent_gemini.extract(c["text"])
                times.append(time.monotonic() - t)
                break
            except intent_gemini.GeminiUnavailable as e:
                last = str(e)
                time.sleep(5 * (attempt + 1))
        if got is None:
            errors.append((c["text"], last[:120]))
            continue
        bad = mismatches(got, c["expect"])
        if bad:
            fails.append((c["text"], bad, c.get("known_gap")))
        else:
            ok += 1
    answered = len(cases) - len(errors)
    print(f"\n=== {spec}: {ok}/{answered} answered correctly = {ok / max(answered, 1):.0%}   "
          f"latency median {statistics.median(times):.2f}s, p90 "
          f"{sorted(times)[int(len(times) * 0.9)]:.2f}s, max {max(times):.2f}s   errors: {len(errors)}")
    for text, bad, gap in fails:
        print(f"   {'(known gap) ' if gap else ''}{text[:60]!r}: {bad}")
    for text, err in errors:
        print(f"   ERROR {text[:40]!r}: {err}")


if __name__ == "__main__":
    args = sys.argv[1:]
    limit = None
    if "--limit" in args:
        i = args.index("--limit")
        limit = int(args[i + 1])
        args = args[:i] + args[i + 2:]
    cases = CASES[:limit] if limit else CASES
    rule_ok = sum(1 for c in cases if not mismatches(extract_intent_rule(c["text"]), c["expect"]))
    print(f"rule engine: {rule_ok}/{len(cases)} = {rule_ok / len(cases):.0%}")
    for m in args or [intent_gemini.model_name()]:
        run_model(m, cases)
