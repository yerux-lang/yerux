#!/usr/bin/env python3
"""Fuzz the native selfhost compiler against properties (no previous compiler compiler, no native backend, no system compiler).

For every mutated program the harness checks, on `yerux-self` alone:
  * the compiler never crashes or hangs, and `check` gives the same verdict and first diagnostic twice;
  * `check` and `build` agree on acceptance; a rejection is reported as `matched-rejection`;
  * two builds give byte-identical executables (determinism);
  * the optimized and the `--no-opt` executables have the same stdout and exit status (the reference that the C
    backend used to be), and a second run of the same executable gives the same result;
  * `fmt` is idempotent and does not change the program (`yerux ir` before and after formatting is identical).
"""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from functools import partial
import json
import os
from pathlib import Path
import random
import re
import signal
import subprocess
import tempfile

import fuzz_backends
import fuzz_syntax
import fuzz_valid
import mutators_semantic


ROOT = Path(__file__).resolve().parents[2]
ERROR = re.compile(rb"^error(?:\[[^\]]+\])?: .*", re.MULTILINE)
LEX_ERROR = re.compile(rb"^Error:([0-9a-f]+):\d+:\d+:\d+$", re.MULTILINE)
STAGE_CRASH = re.compile(rb"^yerux-self: .*: signal \d+$", re.MULTILINE)


@dataclass(frozen=True)
class Outcome:
    status: int | None
    stdout: bytes
    stderr: bytes


def invoke(command, cwd, timeout):
    with subprocess.Popen(
        command, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, start_new_session=True,
        env=dict(os.environ, LC_ALL="C", NO_COLOR="1", TMPDIR=str(cwd)),
    ) as child:
        try:
            stdout, stderr = child.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            stdout, stderr = child.communicate()
            return Outcome(None, stdout, stderr)
        return Outcome(child.returncode, stdout, stderr)


def first_error(outcome):
    for stream in (outcome.stderr, outcome.stdout):
        match = ERROR.search(stream)
        if match:
            return match[0].decode("utf-8", errors="replace")
        match = LEX_ERROR.search(stream)
        if match:
            return "error: " + bytes.fromhex(match[1].decode("ascii")).decode("utf-8", errors="replace")
    for line in outcome.stderr.splitlines() + outcome.stdout.splitlines():
        if line.strip():
            return line.decode("utf-8", errors="replace")
    return ""


def crashed(outcome):
    return outcome.status is not None and (outcome.status < 0 or outcome.status >= 101 or STAGE_CRASH.search(outcome.stderr))


def inspect_case(source, selfhost, timeout, runtime_timeout=3):
    with tempfile.TemporaryDirectory(prefix="yerux-fuzz-selfhost-") as directory:
        work = Path(directory)
        path = work / "case.yx"
        path.write_text(source, encoding="utf-8")
        check = invoke([selfhost, "check", path], work, timeout)
        results = {"check": check}
        ok = check.status == 0
        messages = [first_error(check) if not ok else "", ""]
        if check.status is None:
            return "compiler-timeout", messages, results
        if crashed(check):
            if crash := STAGE_CRASH.search(check.stderr):
                messages[1] = crash[0].decode("utf-8", errors="replace")
            return "compiler-crash", messages, results
        again = invoke([selfhost, "check", path], work, timeout)
        results["check-again"] = again
        if (again.status, first_error(again)) != (check.status, first_error(check)):
            messages[1] = first_error(again)
            return "nondeterministic-diagnostic", messages, results
        exe, exe2, slow = work / "program", work / "program2", work / "program-noopt"
        build = invoke([selfhost, "build", path, "-o", exe], work, timeout)
        results["build"] = build
        if build.status is None:
            return "compiler-timeout", messages, results
        if crashed(build):
            messages[1] = first_error(build)
            return "compiler-crash", messages, results
        if not ok:
            if build.status == 0:
                return "check-build-disagree", messages, results
            return "matched-rejection", messages, results
        if build.status != 0:
            messages[1] = first_error(build)
            # an accepted program the native backend does not lower yet is a known gap, not a compiler bug
            return ("native-gap" if b"unsupported" in build.stderr + build.stdout else "build-rejects"), messages, results
        build2 = invoke([selfhost, "build", path, "-o", exe2], work, timeout)
        noopt = invoke([selfhost, "build", path, "--no-opt", "-o", slow], work, timeout)
        results.update({"build-again": build2, "build-noopt": noopt})
        if build2.status != 0 or exe.read_bytes() != exe2.read_bytes():
            return "nondeterministic-build", messages, results
        if noopt.status != 0:
            messages[1] = first_error(noopt)
            return "noopt-rejects", messages, results
        formatted = invoke([selfhost, "fmt", "--stdout", path], work, timeout)
        results["fmt"] = formatted
        if formatted.status != 0:
            messages[1] = first_error(formatted)
            return "fmt-rejects", messages, results
        once = work / "once.yx"
        once.write_bytes(formatted.stdout)
        twice = invoke([selfhost, "fmt", "--stdout", once], work, timeout)
        if twice.status != 0 or twice.stdout != formatted.stdout:
            return "fmt-not-idempotent", messages, results
        ir_before = invoke([selfhost, "ir", path], work, timeout)
        ir_after = invoke([selfhost, "ir", once], work, timeout)
        if ir_before.status == 0 and (ir_after.status != 0 or ir_after.stdout != ir_before.stdout):
            results["ir-before"], results["ir-after"] = ir_before, ir_after
            return "fmt-changed-program", messages, results

        fast, slow_run = (invoke([program], work, runtime_timeout) for program in (exe, slow))
        results.update({"run": fast, "run-noopt": slow_run})
        if fast.status is None and slow_run.status is None:
            return "shared-runtime-timeout", messages, results
        if None in (fast.status, slow_run.status):
            return "runtime-timeout", messages, results
        if (fast.status, fast.stdout) != (slow_run.status, slow_run.stdout):
            return "optimizer-difference", messages, results
        repeat = invoke([exe], work, runtime_timeout)
        results["run-again"] = repeat
        if (repeat.status, repeat.stdout) != (fast.status, fast.stdout):
            return "runtime-nondeterminism", messages, results
        if fast.status < 0:
            return "runtime-signal", messages, results
        return "matched-execution", messages, results


def corpus(selfhost):
    seeds = {"tests": [], "examples": []}
    for origin in seeds:
        for file in sorted((ROOT / origin).glob("*.yx")):
            source = file.read_text(encoding="utf-8")
            if (re.match(r"e\d", file.name) or len(source) > 4000 or "fn main" not in source
                    or fuzz_valid.BAD.search(source) or "import " in source
                    or re.search(r"\b(extern|unsafe|unlink|write_file)\b", source)):
                continue
            if invoke([selfhost, "check", file], ROOT, 5).status == 0:
                seeds[origin].append((str(file.relative_to(ROOT)), source))
    return seeds


def generate(selfhost, seed, count):
    seeds = corpus(selfhost)
    if not all(seeds.values()):
        raise ValueError("no valid standalone seeds in tests/ or examples/")
    profiles = tuple(fuzz_backends.GENERATORS)
    mutators = (fuzz_valid.mutate, fuzz_syntax.mutate, mutators_semantic.mutate)
    index = seed
    seen = set()
    while len(seen) < count:
        rng = random.Random(index)
        origin = ("tests", "examples", "generated")[index % 3]
        if origin == "generated":
            profile = profiles[(index // 3) % len(profiles)]
            name = f"generated/{profile}"
            base = fuzz_backends.GENERATORS[profile](rng)
        else:
            name, base = rng.choice(seeds[origin])
        mutator = mutators[(index // 3) % len(mutators)]
        source = mutator(base, rng)
        for _ in range(5):
            if source != base:
                break
            source = mutator(base, rng)
        if source != base and source not in seen:
            seen.add(source)
            yield index, name, source
        index += 1


def run_case(case, *, out, selfhost, timeout, runtime_timeout):
    index, name, source = case
    kind, messages, results = inspect_case(source, selfhost, timeout, runtime_timeout)
    record = {"case": index, "origin": name, "kind": kind, "messages": messages,
              "statuses": {label: value.status for label, value in results.items()}}
    if not kind.startswith("matched-"):
        saved = out / f"case-{index}"
        saved.mkdir()
        (saved / "case.yx").write_text(source, encoding="utf-8")
        (saved / "result.json").write_text(json.dumps(record, ensure_ascii=False, indent=2))
        for label, value in results.items():
            (saved / f"{label}.out").write_bytes(value.stdout)
            (saved / f"{label}.err").write_bytes(value.stderr)
    return record


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--selfhost", type=Path, default=os.environ.get("YERUX_SELFHOST", ROOT / "target/selfhost-native/yerux-self"))
    parser.add_argument("--seed", type=int, default=0)
    parser.add_argument("--count", type=int, default=2000)
    parser.add_argument("--jobs", "-j", type=int, default=4)
    parser.add_argument("--timeout", type=float, default=20, help="seconds per compiler invocation")
    parser.add_argument("--runtime-timeout", type=float, default=3, help="seconds per generated executable")
    parser.add_argument("--out", required=True, type=Path, help="new directory for results")
    parser.add_argument("files", nargs="*", type=Path, help="compare these files instead of generating cases")
    options = parser.parse_args()
    if min(options.jobs, options.count, options.timeout, options.runtime_timeout) <= 0:
        parser.error("jobs, count and timeout must be positive")
    selfhost = options.selfhost.resolve()
    if not os.access(selfhost, os.X_OK):
        parser.error(f"compiler is not executable: {selfhost}")
    options.out.mkdir(parents=True, exist_ok=False)
    cases = ((index, str(file), file.read_text(encoding="utf-8"))
             for index, file in enumerate(options.files)) if options.files else generate(selfhost, options.seed, options.count)
    checker = partial(run_case, out=options.out, selfhost=selfhost,
                      timeout=options.timeout, runtime_timeout=options.runtime_timeout)
    counts = Counter()
    with (options.out / "results.jsonl").open("w", encoding="utf-8") as log:
        with ThreadPoolExecutor(max_workers=options.jobs) as pool:
            for record in pool.map(checker, cases):
                counts[record["kind"]] += 1
                log.write(json.dumps(record, ensure_ascii=False) + "\n")
                log.flush()
    print(json.dumps(dict(sorted(counts.items())), indent=2))
    total = sum(counts.values())
    matched = counts["matched-execution"] + counts["matched-rejection"]
    inconclusive = counts["shared-runtime-timeout"] + counts["native-gap"]
    flagged = total - matched - inconclusive
    print(f"cases={total} matched={matched} flagged={flagged} inconclusive={inconclusive}")
    return int(flagged != 0 or inconclusive != 0)


if __name__ == "__main__":
    raise SystemExit(main())
