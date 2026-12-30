"""Audit QV72 command logs. Run inside the private experiment directory."""

import ast
import csv
import json
import re
import sys
from pathlib import Path

from live_compare import read


def check(source):
    # Match the entire AST to reviewed sources. Never run text supplied by a model.
    prefix = (
        "def delay(n):\n    if n < 0:\n        raise ValueError('bad attempt')\n    "
    )
    endings = [
        "return min(37, 3 * 2 ** min(n, 4))",
        "return min(37, 3 * 2 ** n)",
        "return min(3 * 2 ** min(n, 4), 37)",
        "return 37 if n >= 4 else 3 * 2 ** n",
        "return min(3 * 2 ** n, 37)",
        "if n >= 4:\n        return 37\n    return 3 * 2 ** n",
    ]
    reviewed = {ast.dump(ast.parse(prefix + end)): prefix + end for end in endings}
    implementation = reviewed.get(ast.dump(ast.parse(source)))
    if implementation is None:
        raise ValueError(
            "Unreviewed implementation. Inspect it before extending the rubric."
        )
    scope = {"__builtins__": {}, "min": min, "ValueError": ValueError}
    exec(implementation, scope)  # noqa: S102 - only hardcoded reviewed functions
    delay = scope["delay"]
    tests = [delay(n) == min(37, 3 * 2**n) for n in [0, 1, 2, 3, 4, 5, 6, 12, 100]]
    for n in [-1, -9]:
        try:
            delay(n)
        except ValueError as error:
            tests.append(str(error) == "bad attempt")
        else:
            tests.append(False)
    return sum(tests)


def score(text):
    fields = json.loads(text[text.index("[") : text.rindex("]") + 1])
    assert len(fields) == 11
    expected = [
        "Lyra",
        90,
        37,
        "Mai",
        None,
        "QUEUE_ZONE",
        "RQ-81",
        "test_backoff",
        [3, 6, 12, 24, 37, 37, 37],
        "bad attempt",
    ]
    hits = [
        value == expected[i] if i != 4 else "deterministic replay" in value.lower()
        for i, value in enumerate(fields[:-1])
    ]
    return (
        sum(hits),
        check(fields[-1]),
        " ".join(str(i + 1) for i, v in enumerate(hits) if not v),
    )


def audit():
    out = csv.writer(sys.stdout, lineterminator="\n")
    grade_columns = (
        "hit unused reply" if "--progress" in sys.argv else "fields10 tests11 missed"
    )
    out.writerow(
        (
            "receiver model method run prep_ms wall_ms input cached write uncached output list_usd "
            + grade_columns
        ).split()
    )
    for path in sorted(Path(".").glob("*.log")):
        if not path.stat().st_size:
            continue
        if bool(re.search(r"-(before|after)", path.stem)) != ("--progress" in sys.argv):
            continue
        agent, method, i = re.fullmatch(
            r"(claude|codex)-([a-z]+)([123]?)", path.stem
        ).groups()
        sid, answer = read(path.stem, agent)
        if agent == "claude":
            d = json.loads(path.read_text())
            (model,) = d["modelUsage"]
            assert model == "claude-sonnet-5-5"
            u = d["usage"]
            cached, write = (
                u["cache_read_input_tokens"],
                u["cache_creation_input_tokens"],
            )
            total = u["input_tokens"] + cached + write
            # Claude reports cumulative list cost on resume, despite per-call usage.
            previous = 0
            if method == "summary":
                prior = "seed" if i == "1" else "summary1"
                previous = json.loads(Path(f"claude-{prior}.log").read_text())[
                    "total_cost_usd"
                ]
            cost = round(d["total_cost_usd"] - previous, 7)
        else:
            (f,) = Path.home().glob(".codex/sessions/*/*/*/*" + sid + ".jsonl")
            log = list(map(json.loads, f.read_text().splitlines()))
            (model,) = {
                e["payload"]["model"] for e in log if e["type"] == "turn_context"
            }
            assert model == "gpt-6.3-astra"
            counts = [
                e["payload"]["info"]["last_token_usage"]
                for e in log
                if e["type"] == "event_msg"
                and e["payload"].get("type") == "token_count"
                and e["payload"].get("info")
                and e["payload"]["info"]["last_token_usage"]["input_tokens"]
            ]
            u = counts[int(i) if method == "summary" else 0]
            assert len(counts) == (3 if method in ("seed", "summary") else 1)
            total, cached, write = (
                u["input_tokens"],
                u["cached_input_tokens"],
                u["cache_write_input_tokens"],
            )
            cost = ""
        prep = path.with_suffix(".prep")
        if method == "native":
            source = "codex" if agent == "claude" else "claude"
            prep = Path(f"{source}-import{i}.ms")
        if method in ("before", "after"):
            grade = (int(answer.strip() == "REDIS_URL"), "", answer.strip())
        else:
            grade = score(answer) if method not in ("seed", "summary") else ("", "", "")
        out.writerow(
            [
                agent,
                model,
                method,
                i,
                prep.read_text() if prep.exists() else 0,
                path.with_suffix(".ms").read_text(),
                total,
                cached,
                write,
                total - cached,
                u["output_tokens"],
                cost,
                *grade,
            ]
        )


if __name__ == "__main__":
    audit()
