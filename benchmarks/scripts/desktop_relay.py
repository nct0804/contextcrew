#!/usr/bin/env python3
"""Audit the NOVA-9 desktop relay. Pass Claude and Codex JSONL inputs, in order.

Read only. Emit one CSV row per live request on stdout. Reject unexpected
transcript shapes before emitting anything. Never echo input data in errors.
"""
import csv
import json
import re
import sys
from collections import Counter
from collections.abc import Iterator
from dataclasses import dataclass
from datetime import datetime


def check(condition, reason):
    if not condition:
        raise ValueError(reason)


def read(source):
    with open(source, encoding="utf-8") as stream:
        return [json.loads(line) for line in stream]


def ms(event: dict) -> int:
    return round(datetime.fromisoformat(event["timestamp"].replace("Z", "+00:00")).timestamp() * 1000)


def groups(events, starts):
    indices = [i for i, event in enumerate(events) if starts(event)]
    return [events[i:j] for i, j in zip(indices, indices[1:] + [len(events)])]


@dataclass
class Turn:
    agent: str
    session: str
    prompt: str
    answer: str
    start: int
    end: int
    hooks: list[str]
    metrics: dict


def tokens(inputs, reads, writes, outputs, reasoning):
    check(all(type(n) is int and n >= 0 for n in (inputs, reads, writes, outputs, reasoning))
          and reads + writes <= inputs and reasoning <= outputs, "Invalid token breakdown")
    return dict(input_tokens=inputs, cache_read_tokens=reads, cache_write_tokens=writes,
                other_input_tokens=inputs - reads - writes, non_read_input_tokens=inputs - reads,
                output_tokens=outputs, reasoning_tokens=reasoning, total_tokens=inputs + outputs)


def claude_turns(events: list[dict]) -> Iterator[Turn]:
    branch = [e for e in events if "uuid" in e]
    check(all(e["parentUuid"] == prev["uuid"] and not e["isSidechain"]
              for prev, e in zip(branch, branch[1:])), "Expected a single Claude branch")
    seen = set()
    for group in groups(events, lambda e: e["type"] == "user"):
        user = group[0]
        request, = [e for e in group if e["type"] == "api-request"]
        blocks = [e for e in group if e["type"] == "assistant"]
        # Thinking and text can carry the same full request accounting.
        key, = {(e["requestId"], e["message"]["id"]) for e in blocks}
        usage = blocks[0]["message"]["usage"]
        check(key not in seen and all(e["requestRef"] == request["id"] and e["sessionId"] == user["sessionId"]
              and e["message"]["usage"] == usage for e in blocks), "Conflicting Claude usage")
        seen.add(key)
        parts = [(e, part) for e in blocks for part in e["message"]["content"]]
        check(all(p["type"] in ("thinking", "text") for _, p in parts), "Unexpected Claude action")
        (reply, text), = [(e, p["text"]) for e, p in parts if p["type"] == "text"]
        hooks = [s for e in group if e["type"] == "attachment"
                 and e["attachment"]["type"] == "hook_additional_context"
                 and e["attachment"]["hookEvent"] == "UserPromptSubmit"
                 for s in e["attachment"]["content"] if s.startswith("[Added by Contextcrew,")]
        reads, writes = usage["cache_read_input_tokens"], usage["cache_creation_input_tokens"]
        metrics = tokens(usage["input_tokens"] + reads + writes, reads, writes,
                         usage["output_tokens"], usage["output_tokens_details"]["thinking_tokens"])
        check(type(user["sentAtMs"]) is int and 0 < user["sentAtMs"] <= ms(user), "Invalid Claude send time")
        metrics.update(extra_usage_blocks=len(blocks) - 1, sent_to_text_ms=ms(reply) - user["sentAtMs"],
                       task_ms=None, first_token_ms=None)
        yield Turn("claude", user["sessionId"], user["message"]["content"], text,
                   ms(user), ms(reply), hooks, metrics)


def codex_turns(events: list[dict], seed: Turn) -> Iterator[Turn]:
    session, = {e["payload"]["id"] for e in events if e["type"] == "session_meta"}
    tasks = groups(events, lambda e: e["type"] == "event_msg" and e["payload"]["type"] == "task_started")
    running = Counter()
    seen = set()
    for index, group in enumerate(tasks):
        messages = [e for e in group if e["type"] == "event_msg"]
        # Desktop may retain only item_completed when saving a thread again.
        if not any(e["payload"]["type"] == "user_message" for e in messages):
            roles = {"UserMessage": "user_message", "AgentMessage": "agent_message"}
            for event in group:
                payload = event.get("payload", {})
                if event["type"] != "event_msg" or payload.get("type") != "item_completed":
                    continue
                item = payload["item"]
                if item["type"] in roles:
                    text = "".join(part["text"] for part in item["content"])
                    messages.append(dict(timestamp=event["timestamp"], payload=dict(
                        type=roles[item["type"]], message=text, phase=item.get("phase"))))
        user, = [e for e in messages if e["payload"]["type"] == "user_message"]
        prompt = user["payload"]["message"]
        replies = [e for e in messages if e["payload"]["type"] == "agent_message"]
        info, = [e["payload"]["info"] for e in messages if e["payload"]["type"] == "token_count"]
        done, = [e["payload"] for e in messages if e["payload"]["type"] == "task_complete"]
        records = [e["payload"] for e in group if e["type"] == "token_usage_record"]
        items = [e["payload"] for e in group if e["type"] == "response_item"]
        check(all(p["type"] in ("message", "additional_tools") for p in items), "Unexpected Codex action")
        # The response items mirror the events. Desktop setup may add another user-role item.
        def texts(role):
            return [part["text"] for p in items if p["type"] == "message" and p["role"] == role
                    for part in p["content"]]

        check(texts("user").count(prompt) == 1 and texts("assistant") == [replies[0]["payload"]["message"]],
              "Inconsistent Codex message copies")
        hooks = [s for s in texts("developer") if s.startswith("[Added by Contextcrew,")]
        if index == 0:
            check(not records and not hooks and prompt.startswith("[Contextcrew imported excerpts")
                  and prompt.split("\n\n")[1] == seed.prompt and prompt.count(" task reference: ") == 1
                  and [e["payload"]["message"] for e in replies] == [seed.answer, "<EXTERNAL SESSION IMPORTED>"],
                  "Expected one mirrored seed exchange")
            offset = info["total_token_usage"]
            check(offset == info["last_token_usage"] and offset["input_tokens"] == offset["output_tokens"] == 0
                  and sum(offset.values()) == offset["total_tokens"], "Unexpected import accounting")
            continue

        record, = records
        reply, = replies
        answer = reply["payload"]["message"]
        check(record["turn_id"] == group[0]["payload"]["turn_id"] == done["turn_id"]
              and record["session_id"] == session and record["response_id"] not in seen
              and reply["payload"]["phase"] == "final_answer" and done["last_agent_message"] == answer,
              "Inconsistent Codex response")
        seen.add(record["response_id"])
        usage = record["usage"]
        running.update(usage)
        check(usage == record["turn_token_usage"] == info["last_token_usage"]
              and dict(running) == record["thread_token_usage"]
              and {k: v + offset[k] for k, v in running.items()} == info["total_token_usage"],
              "Codex request and cumulative counters disagree")
        metrics = tokens(usage["input_tokens"], usage["cached_input_tokens"], usage["cache_write_input_tokens"],
                         usage["output_tokens"], usage["reasoning_output_tokens"])
        check(metrics["total_tokens"] == usage["total_tokens"], "Invalid Codex total")
        metrics.update(extra_usage_blocks=0, sent_to_text_ms=None, task_ms=done["duration_ms"],
                       first_token_ms=done["time_to_first_token_ms"])
        check(type(metrics["task_ms"]) is int and type(metrics["first_token_ms"]) is int
              and 0 <= metrics["first_token_ms"] <= metrics["task_ms"], "Invalid Codex timing")
        yield Turn("codex", session, prompt, answer, ms(user), ms(reply), hooks, metrics)


def verify_delivery(source: Turn, target: Turn, previous_end):
    hook, = target.hooks
    body, ref = hook.split("\n\n", 1)[1].split("\n\n[End of record]\n")
    label = "Claude Code" if source.agent == "claude" else "Codex"
    prompt = source.prompt.removesuffix("\n")
    check(body == f"User: {prompt}\n\n{label}: {source.answer}", "Missing or repeated relay text")
    mark, agent, session, start, end = ref.split(":")
    check((mark, agent, session) == ("contextcrew-ref", source.agent, source.session)
          and int(start) < source.start < int(end) == source.end
          and (previous_end is None or int(start) == previous_end), "Broken relay reference")
    return ref


def normalize(text: str) -> str:
    return text.replace("**", "").strip(' “”"').casefold()


def scores(turns: list[Turn]) -> Iterator[tuple[int, int]]:
    # Derive the answer key from the original user statements, never from a reply.
    # The field numbers follow the requested final table. Keep private values in memory.
    patterns = [
        (1, r"mang tên ([^.]+)"), (1, r"chủ đạo là ([^.]+)"), (1, r"dự án là ([^.]+)"),
        (2, r"đầu tiên là ([^,]+)"), (2, r"mã sản phẩm ([^.]+)"),
        (3, r"giá bán là ([\d.]+ đồng)"), (5, r"giá bán thành ([\d.]+ đồng)"),
        (4, r"khai trương là (\d+/\d+)"), (4, r"địa điểm là ([^.]+)"),
        (6, r"marketing là ([^.]+)"), (7, r"quảng cáo là ([^.]+)"),
        (8, r"slogan chính thức là “([^”]+)”"), (9, r"bán ([\d.]+ chai)"),
    ]
    key = {}
    for field, (step, pattern) in enumerate(patterns, 1):
        value, = re.findall(pattern, turns[step - 1].prompt)
        key[field] = normalize(value)
    check(key[1] == "nova-9" and key[6] != key[7], "Unexpected scenario")
    yield int(turns[0].answer == "OK"), 1
    # Only the requested answers count, excluding acknowledgements of new facts.
    questions = [
        [(1, "Tên thương hiệu"), (2, "Màu chủ đạo"), (3, "Mã dự án")],
        [(4, "Sản phẩm đầu tiên"), (5, "Mã sản phẩm")],
        [(6, "Giá bán hiện tại")],
        [(8, "Ngày khai trương"), (9, "Địa điểm"), (2, "Màu chủ đạo")],
        [(7, "Giá mới nhất"), (6, "Giá cũ")],
        [(10, "Phụ trách marketing"), (7, "Giá bán mới nhất")],
        [(11, "Ngân sách quảng cáo")],
        [(12, "Slogan chính thức"), (3, "Mã dự án ban đầu")],
    ]
    for turn, fields in zip(turns[1:9], questions):
        lines = turn.answer.split("\n\n")[0].splitlines()
        correct = 0
        for line, (field, label) in zip(lines, fields):
            name, _, value = line.removeprefix("- ").partition(" là " if len(fields) == 1 else ":")
            correct += normalize(name) == normalize(label) and normalize(value.removesuffix(".")) == key[field]
        yield correct, len(fields)

    final = turns[-1]
    labels = re.findall(r"^\d+\\?\. (.+?)\\?$", final.prompt, re.MULTILINE)
    check(len(labels) == len(key), "Unexpected final question")
    rows = [line.strip("|").split("|") for line in final.answer.splitlines()[2:]]
    check(len(rows) <= len(labels), "Unexpected extra table rows")
    correct = 0
    for i, (row, label) in enumerate(zip(rows, labels), 1):
        correct += (len(row) == 3 and row[0].strip() == str(i) and normalize(row[1]) == normalize(label)
                    and normalize(row[2]) == key[i])
    yield correct, len(key)


def audit(claude: list[dict], codex: list[dict]) -> list[dict]:
    left = list(claude_turns(claude))
    right = list(codex_turns(codex, left[0]))
    check(len(left) == len(right) == 5 and len({t.session for t in left}) == 1, "Expected five turns per agent")
    turns = [t for pair in zip(left, right) for t in pair]
    check(len({t.prompt.strip() for t in turns}) == len(turns) and not any(t.hooks for t in turns[:2]),
          "Duplicate prompt or unexpected initial delivery")
    # Count literal copies independently of the hook records that establish delivery.
    copies = Counter(re.findall(r"contextcrew-ref:\w+:[\w-]+:\d+:\d+", json.dumps([claude, codex])))
    ends = {}
    totals = Counter()
    rows = []
    for step, (turn, (correct, checks)) in enumerate(zip(turns, scores(turns)), 1):
        check(turn.start < turn.end and (step == 1 or turns[step - 2].end < turn.start), "Overlapping turns")
        phase = "seed" if step == 1 else "first_after_import"
        occurrences = 0
        if step > 2:
            phase = "return"
            source = turns[step - 2]
            ref = verify_delivery(source, turn, ends.get(turn.agent))
            occurrences = copies.pop(ref)
            ends[turn.agent] = source.end
        totals[turn.agent] += turn.metrics["total_tokens"]
        rows.append(dict(step=step, agent=turn.agent, phase=phase,
                         **turn.metrics, agent_running_total_tokens=totals[turn.agent], response_ms=turn.end - turn.start,
                         references=len(turn.hooks), reference_copies=occurrences,
                         hook_chars=sum(map(len, turn.hooks)), correct=correct, checks=checks))
    check(not copies, "Unaccounted relay references")
    return rows


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Expected two JSONL inputs in Claude, Codex order.")
    try:
        result = audit(read(sys.argv[1]), read(sys.argv[2]))
    except (OSError, ValueError, KeyError, TypeError, IndexError, AttributeError, OverflowError, RecursionError):
        sys.exit("Audit failed. Check input order, transcript structure, usage and relay continuity.")
    writer = csv.DictWriter(sys.stdout, fieldnames=result[0].keys(), lineterminator="\n")
    writer.writeheader()
    writer.writerows(result)
