"""Enforce Conventional Commits in the local hook and on GitHub."""

import json
import re
import subprocess
import sys
from pathlib import Path

TITLE = re.compile(
    r"(?:feat|fix|perf|refactor|docs|test|build|ci|chore|style|revert|assets)"
    r"(?:\([a-zA-Z0-9._/-]+\))?(!)?: \S.*"
)


def git(*args):
    return subprocess.check_output(["git", *args], encoding="utf-8").strip()


def mod_paths(paths):
    return any(p.startswith(("Palworld-", "templates/mod/")) for p in paths)


def relevant(*diff):
    if not Path("mods.toml").exists():
        return True
    paths = git("diff", "--no-renames", "--name-only", *diff, "--").splitlines()
    return mod_paths(paths)


def check(message, title_only=False):
    title, _, body = message.strip().partition("\n")
    match = TITLE.fullmatch(title)
    if not match or len(title) > 72:
        sys.exit(f"Expected type(scope): imperative summary (max 72 characters): {title!r}")
    if title_only:
        return
    notes = re.findall(r"^Changelog:(.*)$", body, re.MULTILINE)
    if len(notes) > 1 or any(not re.fullmatch(r" \S.*", note) for note in notes):
        sys.exit("Use one Changelog: skip or Changelog: <summary> footer.")
    migration = re.search(r"^BREAKING CHANGE: \S", body, re.MULTILINE)
    if re.search(r"^BREAKING CHANGE:", body, re.MULTILINE) and not migration:
        sys.exit("Complete the BREAKING CHANGE: <instructions> footer.")
    prose = [
        line for line in body.splitlines() if line.strip() and not re.match(r"^(?:#|[\w-]+:)", line)
    ]
    if match[1] and not (migration or prose):
        sys.exit("Explain migration in the body or a BREAKING CHANGE: <instructions> footer.")


def check_event(event):
    if "pull_request" in event:
        pr = event["pull_request"]
        if relevant(pr["base"]["sha"] + "..." + pr["head"]["sha"]):
            check(pr["title"], title_only=True)
        return
    before, after = event["before"], event["after"]
    revisions = after if before == "0" * 40 else f"{before}..{after}"
    for sha in git("rev-list", "--first-parent", revisions).splitlines():
        if Path("mods.toml").exists():
            paths = git(
                "diff-tree",
                "--root",
                "-r",
                "--no-renames",
                "--name-only",
                "--no-commit-id",
                "--first-parent",
                "-m",
                sha,
            ).splitlines()
            if not mod_paths(paths):
                continue
        check(git("show", "-s", "--format=%B", sha))


if __name__ == "__main__":
    if sys.argv[1] == "--event":
        check_event(json.loads(Path(sys.argv[2]).read_text(encoding="utf-8")))
    elif relevant("--cached"):
        check(Path(sys.argv[1]).read_text(encoding="utf-8"))
