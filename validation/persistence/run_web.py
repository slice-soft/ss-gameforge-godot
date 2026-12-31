#!/usr/bin/env python3
"""Runs the exported Web validation game in a browser and reports what it checked.

    pip install playwright psutil && playwright install chromium firefox webkit
    python3 run_web.py <folder with index.html> --browser chromium [--cycles 20]

The browser keeps user:// in IndexedDB and copies files there after the game has
written them, so a finished write can still be lost. This checks that what is
stored is always whole, and measures how long a save needs to be safe.
Exits with 1 when any check failed.
"""
import argparse
import atexit
import collections
import functools
import http.server
import json
import pathlib
import random
import shutil
import sys
import tempfile
import threading
import time
import urllib.parse

import psutil
from playwright.sync_api import sync_playwright

TIMEOUT = 60
DELAYS = [0, 50, 100, 250, 500, 1000]  # milliseconds between saving and the kill
REPEATS = 4
RESULTS = ("PASS ", "FAIL ", "INFO ", "ACK ")  # what the game prints


class Handler(http.server.SimpleHTTPRequestHandler):
    """Serves the export as it is, only filling in the arguments of the game."""

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        if url.path != "/index.html":
            return super().do_GET()
        game_args = ["--"] + urllib.parse.parse_qs(url.query).get("arg", [])
        page = pathlib.Path(self.directory, "index.html").read_text(encoding="utf-8")
        for old, new in (
            ('"args":[]', f'"args":{json.dumps(game_args)}'),
            ("new Engine(GODOT_CONFIG)", "new Engine({...GODOT_CONFIG, onExit: () => console.log('EXIT')})"),
        ):
            if page.count(old) != 1:
                raise RuntimeError(f"index.html changed: {old} not found once")
            page = page.replace(old, new)
        body = page.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class Server(http.server.ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        # Killing the browser cuts its downloads.
        if not isinstance(sys.exc_info()[1], ConnectionError):
            super().handle_error(request, client_address)


class Browser:
    """A browser with a profile on disk, so storage survives closing or killing it."""

    second_tries = 0  # by all of them

    def __init__(self, playwright, name, profile, url, headed):
        self.type, self.profile, self.url = getattr(playwright, name), profile, url
        # Godot needs WebGL 2, which they turn off on a machine without a graphics card.
        self.options = {
            "chromium": {"args": ["--enable-unsafe-swiftshader"]},
            "firefox": {"firefox_user_prefs": {"webgl.force-enabled": True}},
        }.get(name, {})
        self.options["headless"] = not headed
        self.context = self.page = None
        self.version = "?"
        self.lines = []

    def open(self, phase, **values):
        """Opens the game, twice if it did not start.

        Sometimes the engine hangs in a browser that was just killed, before any
        code of the game runs. That says nothing about the saves, which the second
        try still checks.
        """
        self.load(phase, **values)
        started = self.wait_for(lambda lines: any(line.startswith(RESULTS) for line in lines))
        if started or any(line.startswith("SCRIPT ERROR") for line in self.lines):
            return
        print(f"{phase}: the game did not start, trying again", *self.lines, sep="\n  ", flush=True)
        Browser.second_tries += 1
        self.kill()
        self.load(phase, **values)

    def load(self, phase, **values):
        if self.context is None:
            before = {p.pid for p in psutil.Process().children(recursive=True)}
            self.context = self.type.launch_persistent_context(self.profile, **self.options)
            self.processes = [p for p in psutil.Process().children(recursive=True) if p.pid not in before]
        self.lines = []
        self.page = self.context.new_page()
        self.page.on("console", lambda message: self.lines.append(message.text))
        self.page.on("pageerror", lambda error: self.lines.append(f"PAGE ERROR {error}"))
        query = urllib.parse.urlencode([("arg", f"--{k}={v}") for k, v in {"phase": phase, **values}.items()])
        self.page.goto(f"{self.url}/index.html?{query}")
        self.version = self.page.evaluate("navigator.userAgent")

    def wait_for(self, condition):
        deadline = time.monotonic() + TIMEOUT
        while time.monotonic() < deadline:
            if condition(self.lines):
                return True
            if any(line.startswith("SCRIPT ERROR") for line in self.lines):
                return False
            self.page.wait_for_timeout(5)
        return False

    def close_tab(self):
        self.page.close()

    def kill(self):
        for process in self.processes:
            try:
                process.kill()
            except psutil.NoSuchProcess:
                pass
        psutil.wait_procs(self.processes, timeout=10)
        self.forget()

    def forget(self):
        try:
            self.context.close()
        except Exception:  # it was killed
            pass
        self.context = None


def last(lines, prefix):
    return max((int(line.rsplit(" ", 1)[1]) for line in lines if line.startswith(prefix)), default=0)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("export", type=pathlib.Path)
    parser.add_argument("--browser", choices=["chromium", "firefox", "webkit"], default="chromium")
    parser.add_argument("--headed", action="store_true", help="show the browser: Firefox on Linux needs a screen for WebGL")
    parser.add_argument("--cycles", type=int, default=20, help="how many times it is closed or killed while writing")
    parser.add_argument("--seed", type=int, default=145)
    parser.add_argument("--summary", type=pathlib.Path, help="append a Markdown report to this file")
    args = parser.parse_args()

    handler = functools.partial(Handler, directory=str(args.export.resolve()))
    server = Server(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_port}"

    passed, failed, info = collections.Counter(), collections.Counter(), {}
    left = collections.Counter()

    def collect(phase, lines, finished):
        stored = None
        for line in list(lines):
            kind, _, rest = line.partition(" ")
            if kind == "PASS":
                passed[rest] += 1
            elif kind == "FAIL":
                failed[rest] += 1
                print("FAIL", rest)
            elif kind == "INFO":
                name, _, value = rest.partition("\t")
                if name == "stored":
                    stored = int(value)
                elif name == "done":
                    pass
                elif phase in ("kill", "once"):
                    left[f"{name}: {value}"] += 1
                else:
                    info[name] = value
        if not finished:
            failed[f"{phase}: the game did not finish"] += 1
            print("\n".join(lines[-30:]))
        return stored

    chance = random.Random(args.seed)
    tmp = tempfile.mkdtemp()
    atexit.register(shutil.rmtree, tmp, ignore_errors=True)
    with sync_playwright() as playwright:
        browser = Browser(playwright, args.browser, f"{tmp}/main", url, args.headed)
        for phase in ("first", "second", "cases"):
            browser.open(phase)
            finished = browser.wait_for(lambda lines: "EXIT" in lines)
            collect(phase, browser.lines, finished and f"INFO done\t{phase}" in browser.lines)
            browser.close_tab()
            if not finished:
                sys.exit(1)  # nothing else can work

        # Closing the tab while something is still waiting to be saved.
        browser.forget()
        browser = Browser(playwright, args.browser, f"{tmp}/pending", url, args.headed)
        browser.open("pending")
        browser.wait_for(lambda lines: "INFO done\tpending" in lines)
        browser.page.wait_for_timeout(500)
        browser.close_tab()
        browser.open("pending_check")
        finished = browser.wait_for(lambda lines: "EXIT" in lines)
        collect("pending_check", browser.lines, finished)
        browser.forget()

        # Closed or killed while it writes without stopping.
        browser = Browser(playwright, args.browser, f"{tmp}/kill", url, args.headed)
        saved = configured = stored = 0
        lost = []
        for cycle in range(args.cycles + 1):  # the last run checks the last kill
            browser.open("kill", saved=saved, configured=configured, stored=stored)
            ready = browser.wait_for(lambda lines: last(lines, "ACK settings") > configured + 2)
            seen = collect("kill", browser.lines, ready)
            if seen is not None:
                lost.append(saved - seen)
                stored = seen
            if not ready:
                break
            browser.page.wait_for_timeout(chance.uniform(0, 400))
            if cycle % 2:
                browser.close_tab()
            else:
                browser.kill()
            saved, configured = last(browser.lines, "ACK save"), last(browser.lines, "ACK settings")
        browser.forget()

        # One small save, and the browser killed some time later.
        browser = Browser(playwright, args.browser, f"{tmp}/once", url, args.headed)
        kept = collections.Counter()
        saved = configured = stored = 0
        delay = None
        for delay_next in [d for d in DELAYS for _ in range(REPEATS)] + [None]:
            browser.open("once", saved=saved, configured=configured, stored=stored)
            ready = browser.wait_for(lambda lines: last(lines, "ACK settings") > configured)
            seen = collect("once", browser.lines, ready)
            if delay is not None:
                kept[delay] += seen == saved
                stored = seen or 0
            if not ready:
                break
            saved, configured = last(browser.lines, "ACK save"), last(browser.lines, "ACK settings")
            if delay_next is not None:
                if delay_next:
                    browser.page.wait_for_timeout(delay_next)
                browser.kill()
            delay = delay_next
        browser.forget()

    lines = [
        f"### Web · {args.browser} on {sys.platform} · Godot {info.get('engine', '?')} · {info.get('build', '?')}",
        "",
        f"`{browser.version}`",
        "",
        f"**{'FAIL' if failed else 'PASS'}** — {len(passed)} different checks passed, {len(failed)} failed. "
        f"Closed or killed {args.cycles} times while writing.",
        "",
        *[f"- ❌ {name} (×{count})" for name, count in failed.items()],
        *[f"- {name}: **{value}**" for name, value in info.items() if name.startswith(("closing", "restart"))],
        *([f"- times the game needed a second try to start: {Browser.second_tries}"] if Browser.second_tries else []),
        f"- finished saves missing after closing while writing: {sorted(lost)}",
        *[f"- after a kill, {name} ×{count}" for name, count in sorted(left.items())],
        "",
        "| Killed this long after the save finished | Save kept |",
        "|---|---|",
        *[f"| {delay} ms | {kept[delay]} of {REPEATS} |" for delay in DELAYS],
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
