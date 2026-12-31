#!/usr/bin/env python3
"""Runs the exported validation game and reports what it checked.

    python3 run.py <game executable> [--cycles 40] [--summary file.md]

Every phase is a new process. In the kill phase the game writes without
stopping and is killed (SIGKILL, TerminateProcess on Windows) at a random moment;
the next process checks what was left. Exits with 1 when any check failed.
"""
import argparse
import collections
import pathlib
import random
import subprocess
import sys
import tempfile
import time

TIMEOUT = 60


def read(path):
    return path.read_text(encoding="utf-8").splitlines() if path.exists() else []


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("game", type=pathlib.Path)
    parser.add_argument("--cycles", type=int, default=40, help="how many times the game is killed")
    parser.add_argument("--seed", type=int, default=145)
    parser.add_argument("--summary", type=pathlib.Path, help="append a Markdown report to this file")
    args = parser.parse_args()

    passed, failed, info = collections.Counter(), collections.Counter(), {}
    left_by_kill = collections.Counter()

    with tempfile.TemporaryDirectory() as tmp:
        out, ack, log = (pathlib.Path(tmp) / name for name in ("out.txt", "ack.txt", "log.txt"))

        def start(phase):
            out.unlink(missing_ok=True)
            command = [args.game.resolve(), "--headless", "--", f"--phase={phase}", f"--out={out}", f"--ack={ack}"]
            return subprocess.Popen(command, stdout=open(log, "w"), stderr=subprocess.STDOUT)

        def collect(phase, code=0):
            lines = read(out)
            for line in lines:
                kind, _, rest = line.partition(" ")
                if kind == "PASS":
                    passed[rest] += 1
                elif kind == "FAIL":
                    failed[rest] += 1
                    print("FAIL", rest)
                elif kind == "INFO":
                    name, _, value = rest.partition("\t")
                    if phase == "kill" and name != "done":
                        left_by_kill[f"{name}: {value}"] += 1
                    elif name != "done":
                        info[name] = value
            if f"INFO done\t{phase}" not in lines or code != 0:
                failed[f"{phase}: the game did not finish (exit code {code})"] += 1
                print(log.read_text(encoding="utf-8", errors="replace")[-4000:])

        for phase in ("first", "second", "cases"):
            game = start(phase)
            try:
                code = game.wait(TIMEOUT)
            except subprocess.TimeoutExpired:
                game.kill()
                code = "timeout"
            collect(phase, code)
            if code != 0:
                sys.exit(1)  # nothing else can work

        chance = random.Random(args.seed)
        for cycle in range(args.cycles + 1):  # the last process checks the last kill
            game = start("kill")
            deadline = time.monotonic() + TIMEOUT
            while time.monotonic() < deadline and game.poll() is None:
                # Its own checks are done and it has finished a few writes.
                if "INFO done\tkill" in read(out) and len(read(ack)) > 6:
                    break
                time.sleep(0.01)
            time.sleep(chance.uniform(0, 0.12))
            died = game.poll()
            game.kill()
            game.wait()
            collect("kill")
            if died is not None:
                failed[f"kill: the game stopped by itself (exit code {died})"] += 1
                break

    lines = [
        f"### {info.get('os', '?')} · Godot {info.get('engine', '?')} · {info.get('build', '?')} · {info.get('arch', '?')}",
        "",
        f"**{'FAIL' if failed else 'PASS'}** — {len(passed)} different checks passed, {len(failed)} failed. "
        f"The game was killed {args.cycles} times while writing.",
        "",
        *[f"- ❌ {name} (×{count})" for name, count in failed.items()],
        *[f"- after a kill, {name} ×{count}" for name, count in sorted(left_by_kill.items())],
        *[f"- {name}: {value}" for name, value in info.items() if "file is open" in name],
        "",
        "<details><summary>Checks</summary>",
        "",
        *[f"- {name}" + (f" (×{count})" if count > 1 else "") for name, count in passed.items()],
        "",
        "</details>",
        "",
    ]
    report = "\n".join(lines)
    if args.summary:
        with open(args.summary, "a", encoding="utf-8") as file:
            file.write(report)
    sys.stdout.buffer.write(report.encode("utf-8"))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
