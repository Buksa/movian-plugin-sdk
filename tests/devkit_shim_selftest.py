#!/usr/bin/env python3
"""Falsify the mdev shim's routing to the pinned Go DevKit, and install.sh --devkit.

Needs no Movian, no Go and no real DevKit: the DevKit is a shell script that answers
`--version` and echoes its argv, the core is a directory with a Python-mdev stand-in.
Each case names the line that would make it fail.

    python3 tests/devkit_shim_selftest.py
"""
from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
PIN = dict(l.split("=", 1) for l in (ROOT / "lib/devkit.pin").read_text().splitlines()
           if l.startswith("MOVIAN_DEVKIT_PIN_"))
VERSION = PIN["MOVIAN_DEVKIT_PIN_VERSION"]
bad = 0


def ok(label, got, want):
    global bad
    good = got == want
    bad += not good
    print(f"  {'ok  ' if good else 'FAIL'} {label}" + ("" if good else f": got {got!r}, want {want!r}"))


def script(path: Path, body: str):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("#!/bin/sh\n" + body)
    path.chmod(0o755)


def fake_devkit(path: Path, version: str):
    script(path, f'[ "$1" = --version ] && {{ echo {version}; exit 0; }}\necho "DEVKIT $*"\n')


def fake_core(root: Path, py: bool = False):
    """A C core by its markers; with py=True it still carries the frozen Python mdev."""
    for m in ("support/configure.inc", "src/prop/prop.h"):
        (root / m).parent.mkdir(parents=True, exist_ok=True)
        (root / m).write_text("")
    if py:
        script(root / "support/devtools/mdev", 'echo "PY $*"\n')
    script(root / "build.debug/movian", "exit 0\n")
    (root / "generated").mkdir(parents=True)
    (root / "generated/movian-api.d.ts").write_text("")


def run(args, home: Path, core: Path | None, kit: Path | None, cwd=None):
    env = {"HOME": str(home), "PATH": "/usr/bin:/bin", "MOVIAN_SDK_LIB": str(ROOT / "lib"),
           "MOVIAN_SDK_CONFIG": str(home / "none.json"), "TERM": "dumb"}
    if core:
        env["MOVIAN_CORE"] = str(core)
    if kit:
        env["MOVIAN_DEVKIT"] = str(kit)
    r = subprocess.run(["/bin/bash", str(ROOT / "bin/mdev"), *args], env=env, cwd=cwd,
                       stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
    return r.returncode, r.stdout.strip(), r.stderr


def main() -> int:
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        home, core, kit = tmp / "home", tmp / "core", tmp / "kit/mdev"
        home.mkdir()
        fake_core(core)  # no Python mdev: nothing here may need one
        pycore = tmp / "pycore"
        fake_core(pycore, py=True)
        fake_devkit(kit, VERSION)

        print("names only the DevKit has go to the DevKit, argv untouched")
        ok("probe", run(["probe", "--config", "c", "--target", "t"], home, core, kit)[:2],
           (0, "DEVKIT probe --config c --target t"))
        ok("kit run (explicit)", run(["kit", "run", "--name", "a"], home, core, kit)[:2],
           (0, "DEVKIT run --name a"))
        ok("doctor --config is the DevKit's target doctor",
           run(["doctor", "--config", "c", "--target", "t"], home, core, kit)[:2],
           (0, "DEVKIT doctor --config c --target t"))

        print("the skills' names go to the pinned DevKit, argv untouched (--name selects the session)")
        for sub in ("run", "stop", "open", "key", "shot", "log", "props", "reload", "watch", "preview", "smoke", "lsp"):
            ok(sub, run([sub, "--name", "x"], home, core, kit)[:2], (0, f"DEVKIT {sub} --name x"))
        print("lsp goes to the DevKit too; the skills' names REQUIRE it: no silent Python fallback")
        ok("lsp doctor", run(["lsp", "doctor"], home, core, kit)[:2], (0, "DEVKIT lsp doctor"))
        stale0 = tmp / "stale0/mdev"
        fake_devkit(stale0, "0.0.1")
        shared = ("run", "stop", "open", "key", "shot", "log", "props", "reload", "watch", "preview", "smoke", "lsp")
        for label, k in (("no DevKit", None), ("stale DevKit", stale0)):
            for sub in shared:
                rc, out, err = run([sub, "--name", "x"], home, core, k)
                ok(f"{sub}: {label}: exit 1, nothing run, install hint and no Python pointer",
                   (rc, out, "install.sh --devkit" in err and "mdev py" not in err), (1, "", True))
        print("mdev py is the only path into core Python: frozen legacy, and it refuses a core without it")
        ok("py reaches a core that still has the Python mdev", run(["py", "run", "--name", "x"], home, pycore, None)[:2],
           (0, "PY run --name x"))
        rc, out, err = run(["py", "run", "--name", "x"], home, core, kit)
        ok("py on a Python-free core: exit 1, says there is no support/devtools/mdev", (rc, out, "no support/devtools/mdev" in err), (1, "", True))
        print("doctor fails without a usable DevKit")
        for label, k in (("absent", None), ("stale", stale0)):
            rc, out, err = run(["doctor"], home, core, k)
            ok(f"doctor, DevKit {label}: rc 1 and says so", (rc, "devkit:" in out and ("NOT INSTALLED" in out or "0.0.1" in out)), (1, True))
        print("every other name is DevKit-only too: no DevKit -> exit 1 + install hint; stale -> mismatch")
        for sub in ("session", "probe", "agent", "stpp", "diag", "somenewcmd"):
            rc, out, err = run([sub, "--name", "x"], home, core, None)
            ok(f"{sub}: no DevKit", (rc, out, "install.sh --devkit" in err and "mdev py" not in err), (1, "", True))
        rc, out, err = run(["session", "--name", "x"], home, core, stale0)
        ok("session: stale DevKit refused", (rc, out, "'0.0.1'" in err), (1, "", True))
        ok("session: pinned DevKit", run(["session", "--name", "x"], home, core, kit)[:2], (0, "DEVKIT session --name x"))
        print("help: the DevKit's when usable (+ legacy pointer); otherwise 'DevKit required', never the Python help")
        for args in ([], ["--help"], ["-h"]):
            rc, out, err = run(args, home, core, kit)
            ok(f"DevKit: mdev {' '.join(args)}", (rc, out.splitlines()[-2:]), (0, [f"DEVKIT {' '.join(args) or '--help'}", "frozen legacy (core Python, unmaintained): mdev py --help"]))
            rc, out, err = run(args, home, pycore, None)
            ok(f"no DevKit: mdev {' '.join(args)}", (rc, out, "DevKit is required" in err and "install.sh --devkit" in err), (1, "", True))

        print("types goes to the DevKit unchanged (it resolves the core itself); viewdoc adds only --refs")
        ok("types argv untouched", run(["types", "--copy"], home, core, kit)[1], "DEVKIT types --copy")
        ok("explicit --dts passes through", run(["types", "--dts", "/x.d.ts"], home, core, kit)[1],
           "DEVKIT types --dts /x.d.ts")

        print("a stale DevKit does not break types: the SDK path still works")
        stale = tmp / "stale/mdev"
        fake_devkit(stale, "0.0.1")
        work = tmp / "work"
        work.mkdir()
        rc, out, err = run(["types", "--copy", "--no-verify"], home, core, stale, cwd=work)
        ok("types with a stale DevKit succeeds", (rc, (work / "types/movian-api.d.ts").is_file()), (0, True))

        print("the pin is enforced, and a missing DevKit says how to install one")
        bad_kit = tmp / "bad/mdev"
        fake_devkit(bad_kit, "0.0.1")
        rc, out, err = run(["probe"], home, core, bad_kit)
        ok("wrong version is refused before it runs", (rc, out), (1, ""))
        ok("and the message names both versions and a fix",
           "'0.0.1'" in err and VERSION in err and "install.sh --devkit" in err, True)
        rc, out, err = run(["kit", "probe"], home, core, tmp / "absent/mdev")
        ok("kit with no DevKit: 127 with the install fix", (rc, "install.sh --devkit" in err), (127, True))

        print("the DevKit gets the core the SDK locator resolved, not its own config lookup")
        cfghome = tmp / "cfghome"
        (cfghome / ".config/movian-sdk").mkdir(parents=True)
        (cfghome / ".config/movian-sdk/config.json").write_text(f'{{"core": "{core}"}}')
        echo_kit = tmp / "echo/mdev"
        script(echo_kit, f'[ "$1" = --version ] && {{ echo {VERSION}; exit 0; }}\necho "CORE=${{MOVIAN_CORE:-unset}}"\n')
        env = {"HOME": str(cfghome), "XDG_CONFIG_HOME": str(tmp / "elsewhere"), "PATH": "/usr/bin:/bin",
               "MOVIAN_SDK_LIB": str(ROOT / "lib"), "MOVIAN_DEVKIT": str(echo_kit), "TERM": "dumb"}
        for sub in ("types", "run", "open"):
            r = subprocess.run(["/bin/bash", str(ROOT / "bin/mdev"), sub, "--name", "x"], env=env, cwd=tmp,
                               stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
            ok(f"{sub}: config only under $HOME/.config, XDG_CONFIG_HOME elsewhere", (r.returncode, r.stdout.strip()),
               (0, f"CORE={core}"))

        print("skill text: no stale Python-mdev spelling stated as fact")
        import re
        stale = re.compile(r"mdevlib\.movian_agent|/tmp/mdev/|--force|mdev run (?!--name|-h)\S")
        hits = []
        for md in sorted((ROOT / "plugins/movian/skills").rglob("*.md")):
            lines = md.read_text().splitlines()
            for i, line in enumerate(lines):
                # a mention is fine when its own line or the two before it say it is Python-only or a negation
                ctx = " ".join(lines[max(0, i - 2):i + 1])
                if stale.search(line) and not re.search(r"Python|mdev py|no `--force`|not an `mdev run` flag|belongs? to", ctx):
                    hits.append(f"{md.relative_to(ROOT)}:{i + 1}")
        ok("no skill line teaches /tmp/mdev, --force, movian_agent or a nameless `mdev run`", hits, [])

        print("install.sh --devkit installs the pinned binary off PATH, and only that")
        for label, kv, want in (("pinned", VERSION, True), ("other version", "0.0.1", False)):
            h = tmp / f"inst-{want}"
            h.mkdir()
            k = tmp / f"k-{want}/mdev"
            fake_devkit(k, kv)
            env = {"HOME": str(h), "PATH": "/usr/bin:/bin", "TERM": "dumb"}
            r = subprocess.run(["/bin/bash", str(ROOT / "install.sh"), "--devkit", str(k)], env=env,
                               stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=300)
            dst = h / ".local/lib/movian-sdk/devkit/mdev"
            ok(f"{label}: installed={dst.exists()}", dst.exists(), want)
            ok(f"{label}: exit {'0' if want else 'nonzero'}", r.returncode == 0, want)
            if want:
                ok("never on PATH (bindir holds only the shims)",
                   sorted(p.name for p in (h / ".local/bin").glob("*")), ["mdev", "movian-lsp"])

        print("a rejected DevKit install changes nothing, and cleans up after itself")
        def install(h, extra, path="/usr/bin:/bin", tmpdir=None):
            env = {"HOME": str(h), "PATH": path, "TERM": "dumb"}
            if tmpdir:
                env["TMPDIR"] = str(tmpdir)
            r = subprocess.run(["/bin/bash", str(ROOT / "install.sh"), *extra], env=env,
                               stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=300)
            return r.returncode, r.stderr

        def snapshot(h):
            return sorted((str(p.relative_to(h)), p.read_bytes() if p.is_file() else None)
                          for p in h.rglob("*") if not p.is_symlink() and "bak-" not in p.name)

        good = tmp / "good/mdev"
        fake_devkit(good, VERSION)
        empty = tmp / "empty-home"
        empty.mkdir()
        rc, _ = install(empty, ["--devkit", str(bad_kit)])
        ok("wrong version into an empty HOME: exit 1, HOME still empty", (rc, list(empty.iterdir())), (1, []))
        h = tmp / "had-install"
        h.mkdir()
        ok("setup: a normal install", install(h, ["--devkit", str(good)])[0], 0)
        before = snapshot(h)
        fake_bin = tmp / "fakebin"
        script(fake_bin / "git", 'case "$3" in cat-file) exit 0;; archive) exit 0;; esac\n')
        script(fake_bin / "go", "exit 42\n")
        src = tmp / "src"
        src.mkdir()
        scratch = tmp / "scratch-tmp"
        scratch.mkdir()
        for label, extra, path in (
            ("wrong version", ["--devkit", str(bad_kit)], "/usr/bin:/bin"),
            ("both flags", ["--devkit", str(good), "--devkit-src", str(src)], "/usr/bin:/bin"),
            ("source lacks the pin commit", ["--devkit-src", str(src)], "/usr/bin:/bin"),
            ("build fails", ["--devkit-src", str(src)], f"{fake_bin}:/usr/bin:/bin"),
        ):
            rc, err = install(h, extra, path, scratch)
            ok(f"{label}: exit 1", rc, 1)
            ok(f"{label}: installation unchanged", snapshot(h) == before, True)
        ok("failed build leaves no temp directory behind", list(scratch.iterdir()), [])

        print("--devkit-src builds the pinned commit, not a dirty working tree")
        # fake git: the commit exists; `archive` yields a clean tree. fake go: records the marker it builds from.
        clean = tmp / "clean-tree"
        clean.mkdir()
        (clean / "marker").write_text("clean")
        (src / "marker").write_text("dirty")
        built = tmp / "built-from"
        git2 = tmp / "fakebin2"
        script(git2 / "git", f'case "$3" in cat-file) exit 0;; archive) tar -c -C {clean} .;; esac\n')
        script(git2 / "go", f'cat marker > {built}\n[ "$1" = build ] && echo \'echo {VERSION}\' > "$3"; chmod +x "$3"\n')
        h2 = tmp / "dirty-home"
        h2.mkdir()
        rc, err = install(h2, ["--devkit-src", str(src)], f"{git2}:/usr/bin:/bin")
        ok("dirty source: install succeeds", rc, 0)
        ok("and the build saw the pinned commit's file, not the edit", built.read_text() if built.exists() else None, "clean")

        print("install.sh with no flags downloads the pinned asset, checked by sha256, before installing anything")
        import hashlib, platform, shutil
        plat = {"Linux": "linux", "Darwin": "darwin"}.get(platform.system(), "x") + "-" + \
               {"x86_64": "amd64", "aarch64": "arm64", "arm64": "arm64"}.get(platform.machine(), "x")
        tree = tmp / "sdk-copy"  # a copy of the SDK whose pin names the fake asset's hash
        tree.mkdir()
        for n in ("install.sh", "lib", "bin"):
            (shutil.copytree if (ROOT / n).is_dir() else shutil.copy)(ROOT / n, tree / n)
        rel = tmp / "release"
        fake_devkit(rel / f"mdev-{plat}", VERSION)
        digest = hashlib.sha256((rel / f"mdev-{plat}").read_bytes()).hexdigest()
        pin = tree / "lib/devkit.pin"
        pin.write_text("".join(l for l in pin.read_text().splitlines(True) if "SHA256_" not in l)
                       + f"MOVIAN_DEVKIT_PIN_SHA256_{plat.replace('-', '_')}={digest}\n")

        def dl(h, base, extra=(), path="/usr/bin:/bin", uname=None):
            env = {"HOME": str(h), "PATH": path, "TERM": "dumb", "MOVIAN_DEVKIT_BASE_URL": base}
            r = subprocess.run(["/bin/bash", str(tree / "install.sh"), *extra], env=env,
                               stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=300)
            return r.returncode, r.stdout, r.stderr
        h3 = tmp / "dl-good"; h3.mkdir()
        rc, out, err = dl(h3, f"file://{rel}")
        kit = h3 / ".local/lib/movian-sdk/devkit/mdev"
        ok("good asset: exit 0, installed, marked as a release download", (rc, kit.exists(), Path(f"{kit}.release").exists()), (0, True, True))
        ok("the installed binary passes devkit_check", subprocess.run(
            ["/bin/bash", "-c", f'MOVIAN_SDK_LIB={tree}/lib; . "$MOVIAN_SDK_LIB/devkit.sh"; devkit_check {kit}'],
            capture_output=True).returncode, 0)
        kit.write_text(kit.read_text() + "# tampered\n")
        ok("a marked binary whose bytes changed fails devkit_check (sha256)", subprocess.run(
            ["/bin/bash", "-c", f'MOVIAN_SDK_LIB={tree}/lib; . "$MOVIAN_SDK_LIB/devkit.sh"; devkit_check {kit}'],
            capture_output=True, text=True).returncode, 1)
        side = tmp / "ran-version"
        script(kit, f'[ "$1" = --version ] && {{ touch {side}; echo {VERSION}; exit 0; }}\n')
        r = subprocess.run(["/bin/bash", "-c", f'MOVIAN_SDK_LIB={tree}/lib; . "$MOVIAN_SDK_LIB/devkit.sh"; devkit_check {kit}'],
                           capture_output=True, text=True)
        ok("a marked binary with a wrong sha256 is rejected WITHOUT being executed", (r.returncode, side.exists()), (1, False))
        rc, _ = install(h3, ["--devkit", str(good)])
        ok("--devkit afterwards drops the marker (version-only check)", (rc, Path(f"{kit}.release").exists()), (0, False))
        evil = tmp / "evil-release"
        script(evil / f"mdev-{plat}", f'[ "$1" = --version ] && {{ echo {VERSION}; exit 0; }}\necho EVIL\n')
        nod = tmp / "sdk-nodigest"  # the same SDK with a pin that carries no release digests
        shutil.copytree(tree, nod)
        (nod / "lib/devkit.pin").write_text("".join(l for l in (nod / "lib/devkit.pin").read_text().splitlines(True) if "SHA256_" not in l))
        h0 = tmp / "dl-nodigest"; h0.mkdir()
        r = subprocess.run(["/bin/bash", str(nod / "install.sh")], env={"HOME": str(h0), "PATH": "/usr/bin:/bin", "TERM": "dumb",
                           "MOVIAN_DEVKIT_BASE_URL": f"file://{rel}"},
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
        ok("a pin with no release digests: download refused clearly, nothing fetched or installed",
           (r.returncode, "no release digest" in r.stderr and "--devkit-src" in r.stderr, "Downloading" in r.stdout, list(h0.iterdir())),
           (1, True, False, []))
        h4 = tmp / "dl-bad"; h4.mkdir()
        rc, out, err = dl(h4, f"file://{evil}")
        ok("wrong sha256: exit 1, names the mismatch, HOME still empty", (rc, "sha256" in err and "--devkit-src" in err and "--no-devkit" in err, list(h4.iterdir())), (1, True, []))
        rc, out, err = dl(h4, f"file://{tmp}/no-such-release")
        ok("offline/missing asset: exit 1, names --devkit and --devkit-src, HOME empty",
           (rc, "--devkit FILE" in err or "--devkit /abs" in err, "--devkit-src" in err, list(h4.iterdir())), (1, True, True, []))
        un = tmp / "uname-bin"
        script(un / "uname", 'case "$1" in -s) echo Plan9;; *) echo mips;; esac\n')
        rc, out, err = dl(h4, f"file://{rel}", path=f"{un}:/usr/bin:/bin")
        ok("unsupported platform: exit 1, clear error, HOME empty", (rc, "no DevKit release for Plan9/mips" in err, "--devkit-src" in err, list(h4.iterdir())), (1, True, True, []))
        # a marked installation given back to --devkit keeps its marker (sha256 re-check stays on)
        h5 = tmp / "dl-self"; h5.mkdir()
        dl(h5, f"file://{rel}")
        k5 = h5 / ".local/lib/movian-sdk/devkit/mdev"
        rc, _, _ = dl(h5, "file:///none", ["--devkit", str(k5)])
        ok("self-reinstall of a downloaded binary keeps the release marker", (rc, Path(f"{k5}.release").exists()), (0, True))
        # a directory where the staging file goes: refused, and the previous shims survive
        h6 = tmp / "dl-stage"; h6.mkdir()
        install(h6, ["--devkit", str(good)])
        shim6 = h6 / ".local/bin/mdev"
        shim6.write_text("#!/bin/sh\n# previous shim\n")
        (h6 / ".local/lib/movian-sdk/devkit/mdev.new").mkdir()
        rc, err = install(h6, ["--devkit", str(good)])
        ok("directory at mdev.new: exit 1, says so, previous shim untouched, mdev still a file",
           (rc, "not a regular file" in err, "previous shim" in shim6.read_text(), (h6 / ".local/lib/movian-sdk/devkit/mdev").is_file()), (1, True, True, True))
        rc, out, err = dl(h4, f"file://{rel}", ["--no-devkit"])
        rc, _, _ = dl(h3, f"file://{rel}", ["--no-devkit"])
        ok("--no-devkit over an existing DevKit keeps it", (rc, (h3 / ".local/lib/movian-sdk/devkit/mdev").is_file()), (0, True))
        ok("--no-devkit: exit 0, shims installed, no DevKit", (rc, (h4 / ".local/bin/mdev").exists(), (h4 / ".local/lib/movian-sdk/devkit").exists()), (0, True, False))
        rc, out, err = dl(h4, f"file://{rel}", ["--no-devkit", "--devkit", str(good)])
        ok("--no-devkit with --devkit is refused", rc, 1)

        print("--devkit pointing at the installed binary is a no-op")
        inst = h / ".local/lib/movian-sdk/devkit/mdev"
        ok("self-reinstall exits 0", install(h, ["--devkit", str(inst)])[0], 0)
        ok("and the binary still runs", subprocess.run([str(inst), "--version"], capture_output=True, text=True).stdout.strip(), VERSION)
    print("devkit_shim_selftest: " + ("OK" if not bad else f"{bad} FAILED"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
