"""Release checks for this addon: every file the .toc loads exists and compiles as Lua 5.1,
the .toc has the fields CurseForge and the packager need, and no shipped file names a
character, the account or a local path. Writes a receipt keyed to HEAD into the git dir.

    python scripts/verify.py        (needs `pip install lupa`)
"""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NAME = ROOT.name
BANNED = [r"Tubby\b", r"Lucia", r"Ranger\b", r"Tinkara", r"Custard\b", r"SHELOVSMENOT", r"Andrew", r"personal-os", r"C:\\Repositories"]


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, text=True, check=True).stdout.strip()


def toc_files():
    toc = (ROOT / f"{NAME}.toc").read_text(encoding="utf-8")
    return toc, [line.strip().replace("\\", "/") for line in toc.splitlines() if line.strip() and not line.startswith("#")]


def check_toc():
    toc, files = toc_files()
    problems = [f"missing: {f}" for f in files if not (ROOT / f).exists()]
    for field in ("Interface", "Title", "Author", "Version", "X-Curse-Project-ID"):
        if not re.search(rf"^## {field}: \S", toc, re.M):
            problems.append(f".toc has no {field}")
    return problems


def check_lua():
    try:
        from lupa.lua51 import LuaRuntime
    except ImportError:
        from lupa import LuaRuntime
    lua = LuaRuntime()
    load = lua.eval("function(src, name) local f, err = loadstring(src, name) return err end")
    _, files = toc_files()
    return [f"{f}: {err}" for f in files if f.endswith(".lua") and (ROOT / f).exists()
            and (err := load((ROOT / f).read_text(encoding="utf-8"), f))]


def check_private():
    _, files = toc_files()
    out = []
    for f in [f"{NAME}.toc", *files]:
        p = ROOT / f
        text = p.read_text(encoding="utf-8") if p.exists() else ""
        out += [f"{f} names {b}" for b in BANNED if re.search(b, text)]
    return out


def main():
    stages = []
    for name, fn in (("toc", check_toc), ("lua-syntax", check_lua), ("no-private-names", check_private)):
        problems = fn()
        stages.append({"name": name, "ok": not problems})
        print(f"[{'PASS' if not problems else 'FAIL'}] {name}")
        for p in problems:
            print(f"  {p}")
    all_passed = all(s["ok"] for s in stages)
    git_dir = Path(git("rev-parse", "--absolute-git-dir"))
    receipt = {"sha": git("rev-parse", "HEAD"), "allPassed": all_passed, "stages": stages, "mode": "full"}
    (git_dir / "claude-verify-receipt.json").write_text(json.dumps(receipt, indent=2), encoding="utf-8")
    print("ALL PASSED" if all_passed else "FAILED")
    return 0 if all_passed else 1


if __name__ == "__main__":
    sys.exit(main())
