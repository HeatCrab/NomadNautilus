#!/usr/bin/env python3
"""
Format a C, C++, Python or web source file right after Claude Code edits it.

Only a project that carries its own formatter config is formatted, because
formatting code that has no agreed style is a decision the user makes. The
hook never blocks the edit and stays silent unless it changed the file or
the formatter failed, which usually means a syntax error.
"""

import json
import os
import re
import shutil
import subprocess
import sys

C_EXTENSIONS = {
    ".c",
    ".h",
    ".cc",
    ".cpp",
    ".cxx",
    ".hh",
    ".hpp",
    ".hxx",
    ".cu",
    ".cuh",
}
PYTHON_EXTENSIONS = {".py", ".pyi"}
# Prettier also handles Markdown, YAML and JSON, but those are prose and
# data, where a full rewrite after every edit does more harm than good.
WEB_EXTENSIONS = {
    ".js",
    ".mjs",
    ".cjs",
    ".jsx",
    ".ts",
    ".mts",
    ".cts",
    ".tsx",
    ".css",
    ".scss",
    ".less",
    ".html",
}
CLANG_CONFIGS = (".clang-format", "_clang-format")
RUFF_CONFIGS = ("ruff.toml", ".ruff.toml")
PRETTIER_CONFIG = re.compile(
    r"\.prettierrc(\.(json5?|ya?ml|toml|[cm]?[jt]s))?"
    r"|prettier\.config\.[cm]?[jt]s"
)
RUFF_SECTION = re.compile(r"^\[tool\.ruff[\].]", re.MULTILINE)


def run(command, cwd):
    return subprocess.run(
        command, cwd=cwd, capture_output=True, text=True, timeout=25
    )


def repo_root(directory):
    result = run(["git", "rev-parse", "--show-toplevel"], directory)
    if result.returncode != 0:
        return None
    return os.path.realpath(result.stdout.strip())


def has_ruff_config(directory):
    for name in RUFF_CONFIGS:
        if os.path.isfile(os.path.join(directory, name)):
            return True
    pyproject = os.path.join(directory, "pyproject.toml")
    if os.path.isfile(pyproject):
        with open(pyproject, encoding="utf-8", errors="replace") as f:
            return bool(RUFF_SECTION.search(f.read()))
    return False


def has_clang_config(directory):
    return any(
        os.path.isfile(os.path.join(directory, name)) for name in CLANG_CONFIGS
    )


def has_prettier_config(directory):
    if any(PRETTIER_CONFIG.fullmatch(name) for name in os.listdir(directory)):
        return True
    package = os.path.join(directory, "package.json")
    if os.path.isfile(package):
        with open(package, encoding="utf-8", errors="replace") as f:
            try:
                data = json.load(f)
            except ValueError:
                return False
        return isinstance(data, dict) and "prettier" in data
    return False


def find_config_directory(path, root, check):
    """
    Look for a config from the file's directory up to the repository root.

    The search stops at the root on purpose, since the machine-wide default
    in the home directory would otherwise count as a project config.
    """
    directory = os.path.dirname(path)
    while True:
        if check(directory):
            return directory
        if directory == root or os.path.dirname(directory) == directory:
            return None
        directory = os.path.dirname(directory)


def is_tracked(path, root):
    result = run(["git", "ls-files", "--error-unmatch", "--", path], root)
    return result.returncode == 0


def format_c(path, root):
    if is_tracked(path, root):
        if not shutil.which("git-clang-format"):
            return None
        # Only the lines that differ from HEAD are touched, so code the edit
        # did not change keeps its layout. Force is needed because the edit
        # itself is always an unstaged change.
        command = ["git", "clang-format", "--force", "--quiet", "--", path]
    else:
        if not shutil.which("clang-format"):
            return None
        # git clang-format skips untracked files, and a new file has no old
        # layout worth keeping.
        command = ["clang-format", "-i", path]
    return command


def format_python(path, root):
    if not shutil.which("ruff"):
        return None
    return ["ruff", "format", path]


def format_web(path, root):
    # A project that installs its own Prettier has pinned the version its
    # code is formatted with, so that copy wins over the machine-wide one.
    directory = os.path.dirname(path)
    while True:
        local = os.path.join(directory, "node_modules", ".bin", "prettier")
        if os.path.isfile(local):
            return [local, "--write", path]
        if directory == root or os.path.dirname(directory) == directory:
            break
        directory = os.path.dirname(directory)
    if not shutil.which("prettier"):
        return None
    return ["prettier", "--write", path]


def read_bytes(path):
    with open(path, "rb") as f:
        return f.read()


def main():
    try:
        event = json.load(sys.stdin)
    except ValueError:
        return
    path = (event.get("tool_input") or {}).get("file_path")
    if not path or not os.path.isfile(path):
        return
    path = os.path.realpath(path)
    extension = os.path.splitext(path)[1].lower()
    if extension in C_EXTENSIONS:
        name, check, build = "clang-format", has_clang_config, format_c
    elif extension in PYTHON_EXTENSIONS:
        name, check, build = "ruff format", has_ruff_config, format_python
    elif extension in WEB_EXTENSIONS:
        name, check, build = "prettier", has_prettier_config, format_web
    else:
        return

    root = repo_root(os.path.dirname(path))
    if root is None:
        return
    config_directory = find_config_directory(path, root, check)
    if config_directory is None:
        return
    command = build(path, root)
    if command is None:
        return

    before = read_bytes(path)
    # Prettier reads .prettierignore from the working directory only, and the
    # file normally sits next to the config.
    result = run(command, config_directory)
    if read_bytes(path) != before:
        message = f"{name} reformatted {path} with the project's config."
    elif result.returncode != 0:
        # The exit code alone proves nothing, since git clang-format also
        # returns 1 after a successful reformat. Only an unchanged file makes
        # it a failure.
        detail = (result.stderr or result.stdout).strip()[:1000]
        message = f"{name} failed and left {path} unformatted. {detail}"
    else:
        return
    print(
        json.dumps(
            {
                "hookSpecificOutput": {
                    "hookEventName": "PostToolUse",
                    "additionalContext": message,
                }
            }
        )
    )


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.SubprocessError):
        pass
