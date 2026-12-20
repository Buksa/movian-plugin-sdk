#!/usr/bin/env python3
"""A core without Python devtools works, and nothing executes core Python.

Builds disposable fixture cores (never touches a real checkout): the C markers, a built-binary
stub, and the artifacts that outlive the Python harness (analyzer, metadata, smoke/preview
fixtures), but no support/devtools/{mdev,mdevlib,lsp,movian-lsp,gdb}. Runs `mdev core`,
`install.sh CORE`, `mdev doctor`, `movian-lsp` and `mdev lsp doctor` on it in a scratch HOME.
A second fixture puts a TRAP script at each retired entry point; the trap writes a marker file,
and the marker must stay absent.

Stage 1 (always): a fake DevKit that echoes argv, MOVIAN_CORE and cwd -- proves routing.
Stage 2 (when MOVIAN_STEP6_KIT and MOVIAN_STEP6_CORE name a real pinned DevKit and a real built
core): the fixture is a copy of that core's analyzer, metadata and sources, and the real LSP runs initialize and
shutdown over stdio and `lsp doctor` passes. Otherwise it prints SKIP and says why.

    python3 tests/no_core_python_selftest.py
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PIN = dict(l.split("=", 1) for l in (ROOT / "lib/devkit.pin").read_text().splitlines()
           if l.startswith("MOVIAN_DEVKIT_PIN_"))
VERSION = PIN["MOVIAN_DEVKIT_PIN_VERSION"]
RETIRED = ("mdev", "movian-lsp", "mdevlib/__init__.py", "lsp/__init__.py", "gdb/__init__.py")
bad = 0


def ok(label, got, want=True):
    global bad
    good = got == want
    bad += not good
    print(f"  {'ok  ' if good else 'FAIL'} {label}" + ("" if good else f": got {got!r}, want {want!r}"))
    return good


def script(path: Path, body: str):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("#!/bin/sh\n" + body)
    path.chmod(0o755)


def stub_core(root: Path, trap: Path | None):
    """A C core by its markers + the artifacts that stay; traps at the retired entry points."""
    for f in ("support/configure.inc", "src/prop/prop.h", "generated/movian-api.d.ts"):
        (root / f).parent.mkdir(parents=True, exist_ok=True)
        (root / f).write_text("")
    for d in ("analyze", "metadata", "smokes", "viewpreview"):
        (root / "support/devtools" / d).mkdir(parents=True, exist_ok=True)
    script(root / "build.debug/movian", "exit 0\n")
    script(root / "build.debug/movian-analyze", "exit 0\n")
    if trap:
        for r in RETIRED:
            script(root / "support/devtools" / r, f'echo "$0 $*" >> {trap}\nexit 99\n')


def real_core(root: Path, src: Path, trap: Path | None):
    """A copy of the real core (mtimes kept) without .git, objects or the retired Python. The
    analyzer depfiles name absolute paths, so they are rewritten to the copy: lsp doctor refuses
    sources outside the core it was given."""
    skip = {r.split("/")[0] for r in RETIRED}
    shutil.copytree(src, root, symlinks=True, dirs_exist_ok=True, ignore=lambda d, names: (
        {".git", "build.debug"} if Path(d) == src else skip if Path(d) == src / "support/devtools" else set()))
    shutil.copytree(src / "build.debug", root / "build.debug", symlinks=True, ignore=lambda d, names: {
        n for n in names if n.endswith((".o", ".a")) or (n in ("movian",) and Path(d) == src / "build.debug")})
    script(root / "build.debug/movian", "exit 0\n")
    old = None
    for dep in (root / "build.debug").rglob("*.d"):
        text = dep.read_text(errors="replace")
        if old is None and "/build.debug/" in text:
            old = text.split("/build.debug/")[0].split()[-1]
        if old and old in text:
            dep.write_text(text.replace(old, str(root)))
    if trap:
        for r in RETIRED:
            script(root / "support/devtools" / r, f'echo "$0 $*" >> {trap}\nexit 99\n')


def env_for(home: Path, kit: Path, extra=None):
    return {"HOME": str(home), "PATH": "/usr/bin:/bin", "TERM": "dumb", "MOVIAN_DEVKIT": str(kit),
            "MOVIAN_SDK_LIB": str(ROOT / "lib"), **(extra or {})}


def sh(args, env, cwd, inp=None, timeout=120):
    r = subprocess.run(args, env=env, cwd=cwd, input=inp, capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout, r.stderr


def frame(msg):
    b = json.dumps(msg).encode()
    return b"Content-Length: %d\r\n\r\n" % len(b) + b


def lsp_session(env, cwd, lsp_args=()):
    """initialize + shutdown + exit over stdio; returns (rc, replies, stderr)."""
    data = b"".join(frame(m) for m in (
        {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"processId": None, "rootUri": None, "capabilities": {}}},
        {"jsonrpc": "2.0", "method": "initialized", "params": {}},
        {"jsonrpc": "2.0", "id": 2, "method": "shutdown"},
        {"jsonrpc": "2.0", "method": "exit"}))
    r = subprocess.run(["/bin/bash", str(ROOT / "bin/movian-lsp"), *lsp_args], env=env, cwd=cwd, input=data,
                       capture_output=True, timeout=60)
    out, replies = r.stdout, []
    while out.startswith(b"Content-Length:"):
        head, _, rest = out.partition(b"\r\n\r\n")
        n = int(head.split(b":")[1])
        replies.append(json.loads(rest[:n]))
        out = rest[n:]
    return r.returncode, replies, out, r.stderr.decode()


def phase(tmp: Path, name: str, kit: Path, trapped: bool, real: Path | None):
    print(f"{name}: {'real DevKit + real analyzer' if real else 'fake DevKit'}, retired Python "
          f"{'TRAPPED' if trapped else 'ABSENT'}")
    root, home, work = tmp / f"{name}-core", tmp / f"{name}-home", tmp / f"{name}-plugin"
    trap = tmp / f"{name}-TRAP"
    root.mkdir()
    home.mkdir()
    work.mkdir()
    (real_core(root, real, trap if trapped else None) if real else stub_core(root, trap if trapped else None))
    env = env_for(home, kit)
    del env["MOVIAN_SDK_LIB"]  # the installed copy answers, as for a user

    rc, out, err = sh(["/bin/bash", str(ROOT / "install.sh"), "--devkit", str(kit), str(root)], env, work, timeout=300)
    if not ok("install.sh CORE accepts a core with no Python mdev", (rc, "has no" in err), (0, False)):
        print(err[-2000:])
        return
    ok("and records it in the config", json.loads((home / ".config/movian-sdk/config.json").read_text()).get("core"), str(root))
    mdev = home / ".local/bin/mdev"
    env = env_for(home, kit)
    env.pop("MOVIAN_SDK_LIB")
    env["MOVIAN_SDK_LIB"] = str(home / ".local/lib/movian-sdk")

    ok("mdev core prints it", sh([str(mdev), "core"], env, work)[:2], (0, f"{root}\n"))
    rc, out, err = sh([str(mdev), "doctor"], env, work)
    ok("mdev doctor: artifacts complete, nothing MISSING", ("artifacts: complete" in out, "MISSING" in out), (True, False))
    ok("mdev doctor: reports the legacy Python honestly", f"legacy py: {'present' if trapped else 'absent'}" in out, True)
    ok("mdev doctor: ends with the DevKit lsp doctor", "--- DevKit: mdev lsp doctor ---" in out, True)
    if real:
        ok("mdev doctor: the real lsp doctor passes", "OK lsp initialize/shutdown" in out, True)
    else:
        ok("mdev doctor: the DevKit got `lsp doctor` in the core", f"DEVKIT lsp doctor CORE={root}" in out, True)
    rc, out, err = sh([str(mdev), "lsp", "doctor"], env, work)
    if real:
        ok("mdev lsp doctor: exit 0", (rc, "OK lsp initialize/shutdown" in out), (0, True))
    else:
        ok("mdev lsp doctor goes to the DevKit with the resolved core", (rc, out.strip()), (0, f"DEVKIT lsp doctor CORE={root}"))

    # standalone LSP: from a plugin repo (designated core), and from the core itself (current-worktree choice)
    lsp = home / ".local/bin/movian-lsp"
    decoy = tmp / f"{name}-decoy"  # the designated core: cwd must win when cwd is itself a core
    stub_core(decoy, None)
    for where, label, e in ((work, "from a plugin repo", env),
                            (root, "from a core checkout, not the designated one", {**env, "MOVIAN_CORE": str(decoy)})):
        if real:
            rc, replies, stray, err2 = lsp_session(e, where)
            caps = bool(replies and replies[0].get("result", {}).get("capabilities"))
            ok(f"movian-lsp {label}: initialize answered, shutdown null, exit clean, stdout only frames",
               (rc, caps, [r.get("id") for r in replies], stray), (0, True, [1, 2], b""))
        else:
            rc, out, err2 = sh([str(lsp)], e, where)
            ok(f"movian-lsp {label}: execs `lsp --stdio` in the DevKit with the core",
               (rc, out.strip()), (0, f"DEVKIT lsp --stdio CORE={root}"))

    if trapped:
        ok("no core Python entry point ran (trap marker absent)", trap.exists(), False)
    else:
        rc, out, err = sh([str(mdev), "py", "run", "--name", "x"], env, work)
        ok("mdev py on this core fails clearly", (rc, out, "no support/devtools/mdev" in err), (1, "", True))


def main() -> int:
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        kit = tmp / "kit/mdev"
        script(kit, f'[ "$1" = --version ] && {{ echo {VERSION}; exit 0; }}\necho "DEVKIT $* CORE=$MOVIAN_CORE"\n')
        for trapped in (False, True):
            phase(tmp, "fake-trap" if trapped else "fake-absent", kit, trapped, None)
        rk, rc_ = os.environ.get("MOVIAN_STEP6_KIT"), os.environ.get("MOVIAN_STEP6_CORE")
        if rk and rc_:
            for trapped in (False, True):
                phase(tmp, "real-trap" if trapped else "real-absent", Path(rk), trapped, Path(rc_))
        else:
            print("SKIP real-DevKit stage: set MOVIAN_STEP6_KIT=<pinned mdev> and MOVIAN_STEP6_CORE=<built core>")
    print("no_core_python_selftest: " + ("OK" if not bad else f"{bad} FAILED"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
