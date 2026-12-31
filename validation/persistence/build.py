#!/usr/bin/env python3
"""Exports the validation game with the addons of this checkout.

    python3 build.py --godot godot --out build [--platforms linux windows macos web android ios]

The project is assembled in <out>/project, so nothing is written next to the
sources. Only the needed export templates are downloaded, not the whole package.
Android also needs ANDROID_HOME (with build-tools) and JAVA_HOME. iOS is built for
the simulator, only on a Mac with Xcode, and only when asked for. The official
template runs on Intel simulators: for an Apple silicon one, compile Godot with
"scons platform=ios arch=arm64 simulator=yes target=template_release" and pass the
libgodot file with --ios-library.
"""
import argparse
import io
import os
import pathlib
import shutil
import subprocess
import urllib.request
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
ADDONS = ["ss-gameforge-singleton", "ss-gameforge-save", "ss-gameforge-settings"]
TARGETS = {  # platform: (template, exported file)
    "linux": ("linux_release.x86_64", "validation.x86_64"),
    "windows": ("windows_release_x86_64.exe", "validation.exe"),
    "macos": ("macos.zip", "validation.zip"),
    "web": ("web_nothreads_release.zip", "index.html"),
    "android": ("android_release.apk", "validation.apk"),
    "ios": ("ios.zip", "validation.app"),
}


class RemoteFile(io.RawIOBase):
    """A file on a server that supports Range requests, enough for zipfile."""

    def __init__(self, url):
        head = urllib.request.urlopen(urllib.request.Request(url, method="HEAD"))
        self.url, self.size, self.pos = head.url, int(head.headers["Content-Length"]), 0

    def seekable(self):
        return True

    def readable(self):
        return True

    def tell(self):
        return self.pos

    def seek(self, offset, whence=io.SEEK_SET):
        self.pos = offset + {io.SEEK_SET: 0, io.SEEK_CUR: self.pos, io.SEEK_END: self.size}[whence]
        return self.pos

    def readinto(self, buffer):
        if self.pos >= self.size:
            return 0
        end = min(self.pos + len(buffer), self.size) - 1
        request = urllib.request.Request(self.url, headers={"Range": f"bytes={self.pos}-{end}"})
        with urllib.request.urlopen(request) as response:
            if response.status != 206:
                raise OSError("the server ignored the Range request")
            data = response.read()
        buffer[: len(data)] = data
        self.pos += len(data)
        return len(data)


def fetch_templates(version, platforms, cache):
    cache.mkdir(parents=True, exist_ok=True)
    missing = [TARGETS[p][0] for p in platforms if not (cache / TARGETS[p][0]).exists()]
    if not missing:
        return
    url = (
        "https://github.com/godotengine/godot/releases/download/"
        f"{version}-stable/Godot_v{version}-stable_export_templates.tpz"
    )
    remote = io.BufferedReader(RemoteFile(url), 8 * 1024 * 1024)
    with zipfile.ZipFile(remote) as package:
        for name in missing:
            print("downloading template", name, flush=True)
            partial = cache / (name + ".part")
            with package.open(f"templates/{name}") as source, open(partial, "wb") as target:
                shutil.copyfileobj(source, target, 1024 * 1024)
            partial.chmod(0o755)
            partial.rename(cache / name)


def android_environment(version, out):
    """Godot only takes the SDK paths from its editor settings: use a home of its own."""
    java, sdk = os.environ["JAVA_HOME"], os.environ["ANDROID_HOME"]
    home, key = out / "home", out / "release.keystore"
    settings = f"""[gd_resource type="EditorSettings" format=3]

[resource]
export/android/java_sdk_path = "{java}"
export/android/android_sdk_path = "{sdk}"
"""
    for folder in (home / "godot", home / "Library" / "Application Support" / "Godot"):  # Linux, macOS
        folder.mkdir(parents=True, exist_ok=True)
        (folder / f"editor_settings-{'.'.join(version.split('.')[:2])}.tres").write_text(settings, encoding="utf-8")
    if not key.exists():
        subprocess.run([
            pathlib.Path(java, "bin", "keytool"), "-genkeypair", "-keystore", key, "-alias", "validation",
            "-storepass", "validation", "-keypass", "validation", "-dname", "CN=validation",
            "-keyalg", "RSA", "-validity", "10000",
        ], check=True)
    return {
        **os.environ,
        **dict.fromkeys(("HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"), str(home)),
        "GODOT_ANDROID_KEYSTORE_RELEASE_PATH": str(key),
        "GODOT_ANDROID_KEYSTORE_RELEASE_USER": "validation",
        "GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD": "validation",
    }


def build_for_simulator(exported, app, library):
    """Godot leaves an Xcode project: compile it without a developer account."""
    if library:
        [target] = exported.glob("*.xcframework/*-simulator/libgodot.a")
        shutil.copy2(library, target)
    arch = "arm64" if library else "x86_64"
    [project] = exported.glob("*.xcodeproj")
    subprocess.run([
        "xcodebuild", "-quiet", "-project", project, "-scheme", project.stem, "-configuration", "Release",
        "-sdk", "iphonesimulator", "-destination", "generic/platform=iOS Simulator",
        "-derivedDataPath", exported / "derived", f"ARCHS={arch}", "ONLY_ACTIVE_ARCH=NO", "EXCLUDED_ARCHS=",
        "CODE_SIGN_STYLE=Manual", "CODE_SIGN_IDENTITY=-", "DEVELOPMENT_TEAM=", "PROVISIONING_PROFILE_SPECIFIER=",
        "build",
    ], check=True)
    [built] = (exported / "derived").glob("Build/Products/Release-iphonesimulator/*.app")
    shutil.copytree(built, app, symlinks=True)


def godot(*command, **options):
    """Runs the editor, again if it crashed, as 4.5 has done in CI."""
    result = subprocess.run(command, **options)
    if result.returncode < 0:
        print(f"Godot crashed (signal {-result.returncode}), trying again", flush=True)
        result = subprocess.run(command, **options)
    result.check_returncode()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--godot", default="godot")
    parser.add_argument("--out", type=pathlib.Path, default=pathlib.Path("build"))
    parser.add_argument("--templates", type=pathlib.Path, help="template cache (default: <out>/templates)")
    parser.add_argument("--platforms", nargs="+", choices=TARGETS, default=[t for t in TARGETS if t != "ios"])
    parser.add_argument("--ios-library", type=pathlib.Path, help="libgodot compiled for the arm64 simulator")
    args = parser.parse_args()

    out = args.out.resolve()
    full = subprocess.run([args.godot, "--version"], capture_output=True, text=True, check=True).stdout.strip()
    version = full.split(".stable")[0]
    cache = (args.templates or out / "templates").resolve() / version
    fetch_templates(version, args.platforms, cache)

    project = out / "project"
    shutil.rmtree(project, ignore_errors=True)
    shutil.copytree(HERE / "project", project)
    for addon in ADDONS:
        shutil.copytree(HERE.parents[1] / "addons" / addon, project / "addons" / addon)
    (project / "templates").mkdir()
    (project / "templates" / ".gdignore").touch()
    for platform in args.platforms:
        shutil.copy2(cache / TARGETS[platform][0], project / "templates")

    godot(args.godot, "--headless", "--path", project, "--import")
    for platform in args.platforms:
        target = out / platform / TARGETS[platform][1]
        shutil.rmtree(target.parent, ignore_errors=True)
        target.parent.mkdir(parents=True)
        exported = target
        if platform == "ios":
            exported = target.parent / "xcode" / "validation.ipa"
            exported.parent.mkdir()
        godot(
            args.godot, "--headless", "--path", project, "--export-release", platform, exported,
            env=android_environment(version, out) if platform == "android" else None,
        )
        if platform == "ios":
            build_for_simulator(exported.parent, target, args.ios_library)
        if not target.exists():
            raise SystemExit(f"{platform}: the export did not produce {target}")
        print(f"{platform}: {target} (Godot {full})", flush=True)


if __name__ == "__main__":
    main()
