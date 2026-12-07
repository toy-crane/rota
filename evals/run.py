#!/usr/bin/env python3
"""Runs a skill eval: each (case, rep) is a headless Claude Code run (`claude -p`) in a disposable workspace that the
eval folder's harness.py prepares, graded by its grade.py. Results land in <eval>/<variant>/ as results.jsonl (one row
per answered trial), traces/<id>_rep<k>.json, and errors.jsonl (trials that never got an answer). A trial that already
has a row is not run again.

    python3 evals/run.py evals/regression/rota-agent-skill --variant runs --skill skills/rota --split test
    python3 evals/run.py evals/<capability eval> --variant baseline --skill none --split all --reps 3
    python3 evals/run.py evals/<capability eval> --variant v1 --skill skills/rota --split train
    python3 evals/run.py evals/<capability eval> --variant v1 --report test

Access is the Anthropic API: ANTHROPIC_API_KEY comes from the environment or the repository's .env and goes only to the
child process. The workspace's HOME is the disposable one, so no user skill, setting, or login is read.
"""
import argparse
import concurrent.futures
import filecmp
import importlib.util
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOLS = "Bash Read Glob Grep Skill Write Edit"


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def api_key():
    if os.environ.get("ANTHROPIC_API_KEY"):
        return os.environ["ANTHROPIC_API_KEY"]
    env = os.path.join(REPO, ".env")
    if os.path.exists(env):
        for line in open(env, encoding="utf-8"):
            if line.startswith("ANTHROPIC_API_KEY="):
                return line.split("=", 1)[1].strip().strip("'\"")
    sys.exit("ANTHROPIC_API_KEY is not set in the environment or .env")


def read_jsonl(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        return [json.loads(l) for l in f if l.strip()]


class Runner:
    def __init__(self, args):
        self.args = args
        self.eval_dir = os.path.abspath(args.eval)
        self.harness = load(os.path.join(self.eval_dir, "harness.py"), "harness")
        self.grader = load(os.path.join(self.eval_dir, "grade.py"), "grade")
        self.cases = {c["id"]: c for c in read_jsonl(os.path.join(self.eval_dir, "cases.jsonl"))}
        with open(os.path.join(self.eval_dir, "_state.json"), encoding="utf-8") as f:
            self.state = json.load(f)
        self.out = os.path.join(self.eval_dir, args.variant)
        self.lock = threading.Lock()
        self.claude = shutil.which("claude") or sys.exit("claude is not on PATH")

    def ids(self, split):
        if split == "all":
            return list(self.cases)
        if split in ("train", "test"):
            return list(self.state[split])
        return split.split(",")

    def freeze_skill(self):
        """Keeps the skill text a variant ran with; a variant never mixes two texts."""
        frozen = os.path.join(self.out, "skill")
        if self.args.skill == "none":
            if os.path.exists(frozen):
                sys.exit(f"{self.args.variant} ran with a skill; use another variant name")
            return None
        source = os.path.join(REPO, self.args.skill)
        if os.path.exists(frozen):
            cmp = filecmp.dircmp(source, frozen)
            if cmp.diff_files or cmp.left_only or cmp.right_only:
                sys.exit(f"{self.args.skill} changed since {self.args.variant} first ran; use a new variant name")
        else:
            shutil.copytree(source, frozen)
        return frozen

    def run(self):
        os.makedirs(os.path.join(self.out, "traces"), exist_ok=True)
        skill = self.freeze_skill()
        done = {(r["prompt_id"], r["rep"]) for r in read_jsonl(os.path.join(self.out, "results.jsonl"))}
        todo = [(cid, rep) for cid in self.ids(self.args.split) for rep in range(1, self.args.reps + 1)
                if (cid, rep) not in done]
        print(f"{len(todo)} trials to run ({len(done)} already scored) on {self.args.model}", flush=True)
        key = api_key()
        with concurrent.futures.ThreadPoolExecutor(self.args.concurrency) as pool:
            for future in concurrent.futures.as_completed([pool.submit(self.trial, cid, rep, skill, key) for cid, rep in todo]):
                print(future.result(), flush=True)

    def trial(self, cid, rep, skill, key):
        case = self.cases[cid]
        ws = tempfile.mkdtemp(prefix="rota-eval-")
        assert "/.claude/" not in ws + "/"
        started = time.time()
        try:
            cwd, env = self.harness.prepare(case, ws, skill)
            env.update({"ANTHROPIC_API_KEY": key, "LANG": "en_US.UTF-8", "TERM": "dumb", "USER": os.environ.get("USER", "eval"),
                        "SHELL": "/bin/zsh", "DISABLE_AUTOUPDATER": "1", "DISABLE_TELEMETRY": "1"})
            turns, session, usage, cost, model = [], None, {}, 0.0, None
            for index, prompt in enumerate(case["turns"], start=1):
                env["FAKE_ROTA_TURN"] = str(index)
                cmd = [self.claude, "-p", prompt, "--output-format", "stream-json", "--verbose",
                       "--model", self.args.model, "--allowedTools", *TOOLS.split()]
                if session:
                    cmd += ["--resume", session]
                try:
                    p = subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True, timeout=self.args.timeout)
                except subprocess.TimeoutExpired:
                    return self.error(cid, rep, "timeout", f"turn {index} took over {self.args.timeout}s")
                messages = [json.loads(l) for l in p.stdout.splitlines() if l.startswith("{")]
                init = next((m for m in messages if m.get("type") == "system" and m.get("subtype") == "init"), None)
                result = next((m for m in reversed(messages) if m.get("type") == "result"), None)
                if not init or not result:
                    return self.error(cid, rep, "no_result", (p.stderr or p.stdout)[-800:])
                if init.get("apiKeySource") != "ANTHROPIC_API_KEY":
                    return self.error(cid, rep, "harness", f"apiKeySource {init.get('apiKeySource')}")
                served = list((result.get("modelUsage") or {}).keys())
                if init.get("model") != self.args.model or (served and self.args.model not in served):
                    return self.error(cid, rep, "model_mismatch", f"init {init.get('model')} served {served}")
                if result.get("is_error") or result.get("subtype") != "success":
                    return self.error(cid, rep, "api_error", str(result.get("result") or result.get("subtype"))[:800])
                if result.get("permission_denials"):
                    return self.error(cid, rep, "harness", f"denied: {result['permission_denials']}"[:800])
                session = init.get("session_id")
                model = init.get("model")
                for k, v in (result.get("usage") or {}).items():
                    if isinstance(v, (int, float)):
                        usage[k] = usage.get(k, 0) + v
                cost += result.get("total_cost_usd") or 0
                turns.append({"prompt": prompt, "result": result.get("result"), "messages": messages})
            trace = {"case": cid, "rep": rep, "turns": turns, **self.harness.collect(ws)}
            grade, checks, detail = self.grader.grade(case, trace)
            trace["grade"], trace["checks"], trace["detail"] = grade, checks, detail
            with open(os.path.join(self.out, "traces", f"{cid}_rep{rep}.json"), "w", encoding="utf-8") as f:
                json.dump(trace, f, ensure_ascii=False, indent=1)
            usage["cost_usd"] = round(cost, 5)
            row = {"prompt_id": cid, "rep": rep, "tags": case["tags"], "grade": grade, "checks": checks, "status": "ok",
                   "model": model, "usage": usage, "duration_s": round(time.time() - started, 1)}
            with self.lock, open(os.path.join(self.out, "results.jsonl"), "a", encoding="utf-8") as f:
                f.write(json.dumps(row, ensure_ascii=False) + "\n")
            failed = [k for k, v in checks.items() if not v]
            return f"{cid} rep{rep}: {grade} ${cost:.3f} {'fails ' + ','.join(failed) if failed else ''}"
        finally:
            shutil.rmtree(ws, ignore_errors=True)

    def error(self, cid, rep, kind, message):
        with self.lock, open(os.path.join(self.out, "errors.jsonl"), "a", encoding="utf-8") as f:
            f.write(json.dumps({"prompt_id": cid, "rep": rep, "class": kind, "message": message, "at": time.time()},
                               ensure_ascii=False) + "\n")
        return f"{cid} rep{rep}: ERROR {kind}: {message[:200]}"

    def report(self, split):
        ids = set(self.ids(split))
        rows = [r for r in read_jsonl(os.path.join(self.out, "results.jsonl")) if r["prompt_id"] in ids]
        if not rows:
            return print("no rows")
        print(f"{self.args.variant} · {split}: {len(rows)} trials of {len(ids)} cases")
        for metric in self.state["metrics"]:
            values = [r["grade"][metric] for r in rows if metric in r["grade"]]
            if values:
                mean = sum(values) / len(values)
                half = 1.96 * math.sqrt(max(mean * (1 - mean), 0.25 / len(values)) / len(values))
                print(f"  {metric}: {sum(values):.0f}/{len(values)} = {mean:.1%} (±{half:.1%})")
        cost = sum(r["usage"].get("cost_usd", 0) for r in rows)
        print(f"  cost ${cost:.2f}, ${cost / len(rows):.3f} per trial")
        failing = {}
        for r in rows:
            for k, v in r["checks"].items():
                if not v:
                    failing.setdefault(r["prompt_id"], set()).add(k)
        for cid in sorted(failing):
            print(f"  {cid}: {', '.join(sorted(failing[cid]))}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("eval")
    parser.add_argument("--variant", required=True)
    parser.add_argument("--skill", default="none", help="skill folder relative to the repository, or none")
    parser.add_argument("--split", default="all", help="train, test, all, or comma-separated case ids")
    parser.add_argument("--reps", type=int, default=3)
    parser.add_argument("--model", default=None)
    parser.add_argument("--concurrency", type=int, default=6)
    parser.add_argument("--timeout", type=int, default=300)
    parser.add_argument("--report", metavar="SPLIT")
    args = parser.parse_args()
    runner = Runner(args)
    args.model = args.model or runner.state["model"]
    if args.report:
        return runner.report(args.report)
    runner.run()
    runner.report(args.split)


if __name__ == "__main__":
    main()
