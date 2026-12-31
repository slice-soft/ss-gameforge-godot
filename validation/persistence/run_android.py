#!/usr/bin/env python3
"""Runs the exported Android validation game on an emulator or phone and reports.

    python3 run_android.py <validation.apk> [--serial emulator-5554] [--cycles 20]

Needs adb and a device that is already on. It installs the game, stops it with
"am force-stop" (SIGKILL) while it writes, and uninstalls it at the end. Exits
with 1 when any check failed.
"""
import argparse
import collections
import os
import pathlib
import random
import shutil
import subprocess
import sys
import threading
import time

PACKAGE = "studio.abeki.gameforge.persistence"
TIMEOUT = 60


class Device:
    def __init__(self, serial):
        sdk = pathlib.Path(os.environ.get("ANDROID_HOME", ""), "platform-tools", "adb")
        self.adb = [shutil.which("adb") or str(sdk)] + (["-s", serial] if serial else [])
        self.runs = self.started = self.second_tries = 0
        self.lines, self.log = [], collections.deque(maxlen=60)

    def run(self, *command, check=True):
        result = subprocess.run([*self.adb, *command], capture_output=True, text=True, timeout=180)
        if check and result.returncode:
            raise SystemExit(f"adb {' '.join(command)}: {result.stdout}{result.stderr}")
        return result.stdout.strip()

    def shell(self, command, check=True):
        return self.run("shell", command, check=check)

    def follow_log(self):
        self.run("logcat", "-c")
        self.reader = subprocess.Popen(
            [*self.adb, "logcat", "-v", "raw", "-s", "godot:V", "AndroidRuntime:E", "libc:F"],
            stdout=subprocess.PIPE, text=True, encoding="utf-8", errors="replace",
        )

        def read():
            current = False
            for line in self.reader.stdout:
                line = line.rstrip("\r\n")
                self.log.append(line)
                if line.startswith("RUN "):  # drops what an older process still had to say
                    current = line == f"RUN {self.runs}"
                    if current:
                        self.started = self.runs
                elif current:
                    self.lines.append(line)

        threading.Thread(target=read, daemon=True).start()

    def install(self, apk, *options):
        """A device that has just booted can fail to install for a while."""
        for tries_left in (2, 1, 0):
            result = subprocess.run(
                [*self.adb, "install", *options, str(apk)], capture_output=True, text=True, timeout=300,
            )
            if result.returncode == 0:
                return
            output = result.stdout + result.stderr
            if "INSTALL_" in output or not tries_left:  # the device answered no, or never answers
                raise SystemExit(f"adb install: {output}")
            print(f"adb install failed, trying again: {output}", flush=True)
            time.sleep(10)

    def start(self, phase, how=""):
        """Starts the game, twice if the system closed it before it ran any code.

        That happens on a device that has just booted, and says nothing about the
        saves, which the second try still checks.
        """
        self.launch(phase, how)
        if not self.wait(lambda: self.started == self.runs):
            print(f"{phase}: the game did not start, trying again", *self.log, sep="\n  ", flush=True)
            self.second_tries += 1
            self.stop()
            self.launch(phase, how)

    def launch(self, phase, how):
        self.runs += 1
        self.lines = []
        self.shell(f"setprop debug.gameforge.args '--phase={phase} --run={self.runs} --how={how.replace(' ', '_')}'")
        self.shell(f"am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p {PACKAGE}")

    def running(self):
        return bool(self.shell(f"pidof {PACKAGE}", check=False))

    def stop(self):
        self.shell(f"am force-stop {PACKAGE}")

    def wait(self, condition, timeout=TIMEOUT):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if condition():
                return True
            if self.reader.poll() is not None:
                raise SystemExit("adb logcat stopped: the connection to the device was lost")
            time.sleep(0.05)
        return False


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("apk", type=pathlib.Path)
    parser.add_argument("--serial", help="which device, when there is more than one")
    parser.add_argument("--cycles", type=int, default=20, help="how many times it is killed while writing")
    parser.add_argument("--seed", type=int, default=145)
    parser.add_argument("--summary", type=pathlib.Path, help="append a Markdown report to this file")
    args = parser.parse_args()

    passed, failed, info = collections.Counter(), collections.Counter(), {}
    left_by_kill = collections.Counter()
    device = Device(args.serial)

    def collect(phase, problem=None):
        for line in list(device.lines):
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
        if problem:
            failed[f"{phase}: {problem}"] += 1
            print("\n".join(device.log))

    def finished(phase):
        return device.wait(lambda: f"INFO done\t{phase}" in device.lines)

    def run_to_the_end(phase, how=""):
        device.start(phase, how)
        if not finished(phase):
            collect(phase, "the game did not finish")
            return False
        closed = device.wait(lambda: not device.running(), 15)
        collect(phase, None if closed else "the game did not close")
        device.stop()
        return closed

    def report_and_exit():
        model = device.shell("getprop ro.product.model")
        release, api = device.shell("getprop ro.build.version.release"), device.shell("getprop ro.build.version.sdk")
        emulator = device.shell("getprop ro.kernel.qemu", check=False) == "1" or device.shell("getprop ro.boot.qemu") == "1"
        lines = [
            f"### Android {release} (API {api}) · {'emulator' if emulator else 'phone'} · Godot {info.get('engine', '?')}"
            f" · {info.get('build', '?')} · {info.get('arch', '?')}",
            "",
            f"{model}, {device.shell('getconf PAGE_SIZE', check=False)} byte pages, "
            f"`/data` on {device.shell('stat -f -c %T /data', check=False)}",
            "",
            f"**{'FAIL' if failed else 'PASS'}** — {len(passed)} different checks passed, {len(failed)} failed. "
            f"Asked to kill the game {args.cycles} times while writing.",
            "",
            *[f"- ❌ {name} (×{count})" for name, count in failed.items()],
            *([f"- times the game needed a second try to start: {device.second_tries}"] if device.second_tries else []),
            *[f"- after a kill, {name} ×{count}" for name, count in sorted(left_by_kill.items())],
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

    device.run("uninstall", PACKAGE, check=False)
    device.install(args.apk)
    device.follow_log()
    try:
        for phase in ("first", "second", "cases"):
            if not run_to_the_end(phase):
                report_and_exit()  # nothing else can work

        # The two ways a player leaves a game on a phone.
        for how, key in (("home, then killed by the system", "HOME"), ("back button", "BACK")):
            device.start("pending", how)
            if not finished("pending"):
                collect("pending", "the game did not start")
                report_and_exit()
            time.sleep(1)
            device.shell(f"input keyevent KEYCODE_{key}")
            if key == "BACK" and not device.wait(lambda: not device.running(), 15):
                collect("back button", "the game did not close")
            time.sleep(1.5)
            device.stop()
            run_to_the_end("pending_check", how)
        device.install(args.apk, "-r")
        run_to_the_end("pending_check", "game updated")

        chance = random.Random(args.seed)
        for cycle in range(args.cycles + 1):  # the last run checks the last kill
            device.start("kill")
            ready = finished("kill") and device.wait(lambda: sum(line.startswith("ACK") for line in device.lines) > 4)
            time.sleep(chance.uniform(0, 0.3))
            alive = device.running()
            device.stop()
            collect("kill", None if ready and alive else "the game stopped by itself")
            if not (ready and alive):
                break
        report_and_exit()
    finally:
        device.reader.kill()
        device.run("uninstall", PACKAGE, check=False)
        device.shell("setprop debug.gameforge.args ''", check=False)


if __name__ == "__main__":
    main()
