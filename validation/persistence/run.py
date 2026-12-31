#!/usr/bin/env python3
"""Runs the exported validation game and reports what it checked.

    python3 run.py <game executable> [--cycles 40] [--summary file.md]
    python3 run.py <validation.app> --ios-simulator "iPhone 17"

The second form creates a new iOS simulator of that model and deletes it at the end.

Every phase is a new process. In the kill phase the game writes without
stopping and is killed (SIGKILL, TerminateProcess on Windows) at a random moment;
the next process checks what was left. Exits with 1 when any check failed.
"""
import argparse
import atexit
import collections
import json
import os
import pathlib
import random
import signal
import subprocess
import sys
import tempfile
import time

TIMEOUT = 60
SIMULATOR_TIMEOUT = 180  # the Intel runners in CI are slow
BUNDLE = "studio.abeki.gameforge.persistence"


def read(path):
    return path.read_text(encoding="utf-8").splitlines() if path.exists() else []


class SimulatorGame:
    """What subprocess.Popen gives for a normal process, for one in the simulator."""

    def __init__(self, pid):
        self.pid = pid

    def poll(self):
        try:
            os.kill(self.pid, 0)
        except ProcessLookupError:
            return "gone"
        return None

    def kill(self):
        if self.poll() is None:
            os.kill(self.pid, signal.SIGKILL)

    def wait(self, timeout=SIMULATOR_TIMEOUT):
        deadline = time.monotonic() + timeout
        while self.poll() is None:
            if time.monotonic() > deadline:
                raise subprocess.TimeoutExpired("game", timeout)
            time.sleep(0.02)


class Simulator:
    def __init__(self, app, model):
        self.app = app
        self.second_tries = 0
        self.device = self.simctl("create", "gameforge-persistence", model)
        atexit.register(self.delete)
        self.simctl("bootstatus", self.device, "-b", timeout=1200)
        self.simctl("install", self.device, app, timeout=600)  # slow in CI, right after booting
        booted = json.loads(self.simctl("list", "-j", "devices", self.device))["devices"]
        self.runtime = next(name for name, devices in booted.items() if devices).rsplit(".", 1)[1]

    def simctl(self, *command, timeout=300):
        result = subprocess.run(["xcrun", "simctl", *command], capture_output=True, text=True, timeout=timeout)
        if result.returncode:
            raise SystemExit(f"simctl {command[0]}: {result.stderr}")
        return result.stdout.strip()

    def start(self, arguments, out):
        """Starts the game, twice if it never got to run its own code.

        The first thing the game does is to create its report. Without one, what
        happened says nothing about the saves, which the second try still checks.
        """
        game = self.launch(arguments)
        deadline = time.monotonic() + SIMULATOR_TIMEOUT
        while not out.exists() and game.poll() is None and time.monotonic() < deadline:
            time.sleep(0.02)
        if not out.exists():
            print(f"{arguments[0]}: the game did not start, trying again ({game.poll() or 'still running'})", flush=True)
            self.second_tries += 1
            game.kill()
            game.wait()
            game = self.launch(arguments)
        return game

    def launch(self, arguments):
        launched = self.simctl("launch", self.device, BUNDLE, "--", *arguments)
        return SimulatorGame(int(launched.rsplit(" ", 1)[1]))

    def leave(self, game, out):
        """The player goes to another app, and later the system kills the game.

        Returns how many seconds the game took to know, or None if it never did.
        """
        self.simctl("launch", self.device, "com.apple.Preferences")
        start = time.monotonic()
        while "PAUSED" not in read(out) and time.monotonic() - start < SIMULATOR_TIMEOUT:
            time.sleep(0.02)
        paused = time.monotonic() - start if "PAUSED" in read(out) else None
        time.sleep(0.5)
        game.kill()
        game.wait()
        return paused

    def delete(self):
        subprocess.run(["xcrun", "simctl", "shutdown", self.device], capture_output=True)
        subprocess.run(["xcrun", "simctl", "delete", self.device], capture_output=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("game", type=pathlib.Path)
    parser.add_argument("--cycles", type=int, default=40, help="how many times the game is killed")
    parser.add_argument("--seed", type=int, default=145)
    parser.add_argument("--summary", type=pathlib.Path, help="append a Markdown report to this file")
    parser.add_argument("--ios-simulator", metavar="MODEL", help='run it in a new iOS simulator, such as "iPhone 17"')
    args = parser.parse_args()
    simulator = Simulator(args.game, args.ios_simulator) if args.ios_simulator else None

    passed, failed, info = collections.Counter(), collections.Counter(), {}
    left_by_kill = collections.Counter()

    with tempfile.TemporaryDirectory() as tmp:
        out, ack, log = (pathlib.Path(tmp) / name for name in ("out.txt", "ack.txt", "log.txt"))

        def start(phase, how=""):
            out.unlink(missing_ok=True)
            if simulator:
                log.write_text("")
                return simulator.start([f"--phase={phase}", f"--out={out}", f"--ack={ack}", f"--how={how}"], out)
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
                print(f"{phase}: the game did not finish (exit code {code}). Its report:", *lines, sep="\n  ")
                print(log.read_text(encoding="utf-8", errors="replace")[-4000:])

        def play(phase, how=""):
            game = start(phase, how)
            code = 0
            if simulator:
                deadline = time.monotonic() + SIMULATOR_TIMEOUT
                while f"INFO done\t{phase}" not in read(out) and time.monotonic() < deadline and game.poll() is None:
                    time.sleep(0.05)
                paused = simulator.leave(game, out)
                if paused is None:
                    code = "it was never told that it went to the background"
                else:
                    print(f"{phase}: in the background after {paused:.1f} s", flush=True)
            else:
                try:
                    code = game.wait(TIMEOUT)
                except subprocess.TimeoutExpired:
                    game.kill()
                    code = "timeout"
            collect(phase, code)
            if f"INFO done\t{phase}" not in read(out) or code != 0:
                sys.exit(1)  # nothing else can work

        for phase in ("first", "second", "cases"):
            play(phase)
        if simulator:
            play("pending")
            play("pending_check", "other_app,_then_killed_by_the_system")
            simulator.simctl("install", simulator.device, args.game)
            play("pending_check", "game_updated")

        chance = random.Random(args.seed)
        for cycle in range(args.cycles + 1):  # the last process checks the last kill
            game = start("kill")
            deadline = time.monotonic() + (SIMULATOR_TIMEOUT if simulator else TIMEOUT)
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
        *([f"Simulator: {args.ios_simulator}, {simulator.runtime}", ""] if simulator else []),
        f"**{'FAIL' if failed else 'PASS'}** — {len(passed)} different checks passed, {len(failed)} failed. "
        f"The game was killed {args.cycles} times while writing.",
        "",
        *[f"- ❌ {name} (×{count})" for name, count in failed.items()],
        *([f"- times the game needed a second try to start: {simulator.second_tries}"] if simulator and simulator.second_tries else []),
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
