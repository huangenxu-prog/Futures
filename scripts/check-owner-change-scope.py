#!/usr/bin/env python3
"""Fail closed on unrecorded production changes. A record is not proof of owner identity."""
import argparse
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ANCHOR = "5c6e1dd8ba64e6214177f991b5bc026c4917268d"
LEDGER = "docs/architecture-change-approvals.json"
SHA = re.compile(r"[0-9a-f]{40}")
REQUIRED = {"owner_request", "scope", "basis", "changes"}

def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)

def protected(path):
    # Experiments can supply bundled runtime; do not exempt that directory.
    # Deliberately require scope evidence for all code/assets in these trees.
    return (path.startswith(("App/", "ChartAssets/", "server/", "Vendor/", "Experiments/"))
            or path == "project.yml"
            or path.startswith(("scripts/prepare-", "scripts/patch-")))

def tree_entry(commit, path):
    row = git("ls-tree", "-z", commit, "--", path)
    if not row:
        return None
    return row.split(b"\t", 1)[0].decode()

def changes(parent, commit):
    paths = git("diff", "--no-renames", "--name-only", "-z", parent, commit).decode().split("\0")
    return {p: {"before": tree_entry(parent,p), "after": tree_entry(commit,p)}
            for p in paths if p and protected(p)}

def ledger(commit):
    if tree_entry(commit, LEDGER) is None:
        return []
    records = json.loads(git("show", f"{commit}:{LEDGER}"))
    if not isinstance(records, list):
        raise ValueError("approval ledger must be an array")
    return records

def validate(old, new, delta):
    if new[:len(old)] != old:
        raise ValueError("approval ledger history changed")
    expected = 1 if delta else 0
    if len(new) != len(old) + expected:
        raise ValueError("every runtime change needs exactly one fresh authorization record")
    if not delta:
        return
    record = new[-1]
    if not isinstance(record, dict) or set(record) != REQUIRED:
        raise ValueError("invalid authorization record fields")
    for key in ("owner_request","scope","basis"):
        if not isinstance(record[key], str) or not record[key].strip():
            raise ValueError("missing explicit authorization: "+key)
    if record["changes"] != delta:
        raise ValueError("approved file/blob scope does not match actual changes")
    if record in old:
        raise ValueError("authorization record reused")

def self_test():
    a = {"App/Views/Foo.swift":{"before":None,"after":"100644 blob "+"a"*40}}
    r = {"owner_request":"仅修复指定缺陷", "scope":"Foo", "basis":"official API", "changes":a}
    validate([], [], {})
    validate([], [r], a)
    for old,new,delta in [
        ([],[],a), ([],[r],{}), ([r],[],{}), ([r],[r],a),
        ([],[r],{"App/Views/Renamed.swift":a["App/Views/Foo.swift"]}),
        ([],[dict(r,owner_request="")],a),
        ([r],[r,r],a),
    ]:
        try:
            validate(old,new,delta)
        except ValueError:
            pass
        else:
            raise AssertionError("unauthorized case passed")
    assert protected("Experiments/LightweightWebWorker/host.js")
    assert protected("server/rebuild/market.py")
    assert not protected("docs/architecture-policy.md")
    print("OWNER_CHANGE_SCOPE_SELF_TEST_OK")

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    head = git("rev-parse", "HEAD").decode().strip()
    if subprocess.run(["git","merge-base","--is-ancestor",ANCHOR,head],cwd=ROOT).returncode:
        raise SystemExit("OWNER_SCOPE_FAILED: migration/anchor requires owner review")
    prior = ANCHOR
    for commit in git("rev-list","--first-parent","--reverse",f"{ANCHOR}..{head}").decode().split():
        parent = git("rev-parse",commit+"^").decode().strip()
        try:
            if parent != prior:
                raise ValueError("first-parent history does not reach approved anchor")
            validate(ledger(parent),ledger(commit),changes(parent,commit))
        except (ValueError,TypeError,subprocess.CalledProcessError) as exc:
            raise SystemExit(f"OWNER_SCOPE_FAILED {commit}: {exc}") from exc
        prior = commit
    print("OWNER_CHANGE_SCOPE_OK", head)

if __name__ == "__main__":
    main()
