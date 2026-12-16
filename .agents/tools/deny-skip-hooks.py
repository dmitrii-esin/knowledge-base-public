#!/usr/bin/env python3
"""Block git hook bypasses in agent shells.

Denied: --no-verify on any git subcommand (git accepts abbreviations down to
--no-veri), git commit -n, a core.hooksPath override (git -c / --config-env, a
GIT_CONFIG_* environment variable, or git config setting any value but .githooks,
or unsetting it), and git commit-tree. The last three skip BOTH hooks, so the
post-commit witness never sees them (D63).

The command is split into segments at shell operators and newlines, and each git
invocation is parsed on its own, so `git log -n 5 && git commit -m x` and a commit
message that mentions --no-verify are allowed. Quoted strings are checked again as
commands of their own, which keeps `bash -c "git commit -n"` blocked.

Three output modes:
  --cursor (default; .cursor/hooks.json beforeShellExecution): JSON on stdout, exit 0.
      A deny carries Cursor's `permission` key plus `decision`/`reason`, which Grok CLI
      reads when it loads .cursor/hooks.json through its Cursor compatibility (Grok
      ignores `permission`; ~/.grok/docs/user-guide/10-hooks.md, read 2026-10-04).
  --claude (.claude/settings.json PreToolUse, D90): a deny prints the reason on stderr
      and exits 2, which blocks the tool call; an allow prints nothing and exits 0, so
      the normal permission flow decides. Never prints an allow decision: in Claude
      Code that would skip the permission prompt. Grok CLI reads the same exit 2 as a deny.
  --antigravity (.agents/hooks.json PreToolUse, matcher run_command, D107): the command is
      at toolCall.args.CommandLine. A deny prints {"decision": "deny", "reason": ...}; an
      allow prints {}, which decodes to DECISION_UNSPECIFIED (an enum value in the agy 1.2.x
      binary), never "allow", which would auto-approve the call. That {} leaves the normal
      approval flow unchanged is NOT yet verified live (#39 step 4).
Claude Code's own deny rules are command-prefix globs; this parser is the layer that
sees `git -C dir commit ...` and the other forms a prefix cannot.
The Gemini CLI BeforeTool mode went with the .gemini/ adapter on 2026-09-28 (D78).
A raw terminal is unchanged: git still accepts the flag; post-commit logs a
--no-verify commit, and nothing logs the other three.
"""
from __future__ import annotations

import json
import os
import re
import shlex
import sys
from typing import Any


REASON = (
    "git hook bypass blocked: --no-verify, git commit -n, a core.hooksPath "
    "override, and git commit-tree all skip the tracked pre-commit hook. "
    "Run the command without them."
)

OPERATORS = set("();<>|&\n`")
NO_VERIFY = "--no-verify"
NO_VERIFY_MIN = len("--no-veri")  # shorter prefixes are ambiguous with --no-verbose
HOOKS_KEY = "core.hookspath"
HOOKS_OK = {".githooks", "./.githooks"}

# git global options that take the next token as their value.
GLOBAL_WITH_VALUE = {"-C", "-c", "--config-env", "--git-dir", "--work-tree",
                     "--namespace", "--super-prefix", "--attr-source"}
# git commit options that take the next token as their value.
COMMIT_LONG_WITH_VALUE = {"--message", "--file", "--reuse-message", "--reedit-message",
                          "--author", "--date", "--fixup", "--squash", "--template",
                          "--cleanup", "--trailer", "--pathspec-from-file"}
COMMIT_SHORT_WITH_VALUE = set("mFCct")   # value is the rest of the cluster or the next token
COMMIT_SHORT_OPTIONAL = set("Su")        # optional value, only when attached
CONFIG_WITH_VALUE = {"-f", "--file", "--blob", "--type", "--default", "--comment", "--value"}
CONFIG_READ = {"--get", "--get-all", "--get-regexp", "--get-urlmatch", "--get-color",
               "--get-colorbool", "-l", "--list", "get", "list"}
CONFIG_UNSET = {"--unset", "--unset-all", "unset"}


def extract_command(obj: Any) -> str:
    if isinstance(obj, str):
        return ""
    if isinstance(obj, dict):
        for key in ("command", "cmd", "CommandLine"):
            val = obj.get(key)
            if isinstance(val, str) and val.strip():
                return val
        nested = obj.get("tool_input")
        if nested is not None:
            found = extract_command(nested)
            if found:
                return found
        for val in obj.values():
            found = extract_command(val)
            if found:
                return found
    if isinstance(obj, list):
        for item in obj:
            found = extract_command(item)
            if found:
                return found
    return ""


def tokenize(command: str) -> list[str]:
    lex = shlex.shlex(command, posix=True, punctuation_chars="".join(OPERATORS))
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    return list(lex)


def segments(tokens: list[str]) -> list[list[str]]:
    out: list[list[str]] = [[]]
    for tok in tokens:
        if tok and set(tok) <= OPERATORS:
            out.append([])
        else:
            out[-1].append(tok)
    return [seg for seg in out if seg]


def is_no_verify(tok: str) -> bool:
    name = tok.split("=", 1)[0]
    return len(name) >= NO_VERIFY_MIN and NO_VERIFY.startswith(name)


def names_hooks_key(text: str) -> bool:
    return HOOKS_KEY in text.lower()


def commit_skips_hooks(args: list[str]) -> bool:
    i = 0
    while i < len(args):
        tok = args[i]
        i += 1
        if tok == "--":
            return False
        if tok.startswith("--"):
            if tok in COMMIT_LONG_WITH_VALUE:
                i += 1
            continue
        if tok.startswith("-") and len(tok) > 1:
            for pos, ch in enumerate(tok[1:], start=1):
                if ch == "n":
                    return True
                if ch in COMMIT_SHORT_WITH_VALUE:
                    if pos == len(tok) - 1:
                        i += 1
                    break
                if ch in COMMIT_SHORT_OPTIONAL:
                    break
    return False


def config_breaks_hooks(args: list[str]) -> bool:
    flags: set[str] = set()
    positional: list[str] = []
    i = 0
    while i < len(args):
        tok = args[i]
        i += 1
        if tok.startswith("-"):
            name = tok.split("=", 1)[0]
            flags.add(name)
            if name in CONFIG_WITH_VALUE and "=" not in tok:
                i += 1
            continue
        positional.append(tok)
    # git 2.46+ subcommand form: git config get|set|unset|list|remove-section|rename-section
    if positional and positional[0] in ("get", "list", "set", "unset", "remove-section", "rename-section"):
        flags.add(positional.pop(0))
    if flags & {"--remove-section", "--rename-section", "remove-section", "rename-section"}:
        return any(p.lower() == "core" for p in positional)
    keys = [n for n, p in enumerate(positional) if p.lower() == HOOKS_KEY]
    if not keys:
        return False
    if flags & CONFIG_UNSET:
        return True
    if flags & CONFIG_READ:
        return False
    k = keys[0]
    if k + 1 >= len(positional):
        return False  # `git config core.hooksPath` reads the value
    return positional[k + 1] not in HOOKS_OK


def segment_blocked(seg: list[str]) -> bool:
    for tok in seg:
        # GIT_CONFIG_PARAMETERS / GIT_CONFIG_KEY_n carry -c overrides through the environment.
        if re.match(r"^GIT_CONFIG\w*=", tok) and names_hooks_key(tok):
            return True
    git_at = next((n for n, tok in enumerate(seg) if os.path.basename(tok) == "git"), None)
    if git_at is None:
        return False
    rest = seg[git_at + 1:]
    i = 0
    while i < len(rest) and rest[i].startswith("-"):
        tok = rest[i]
        i += 1
        name = tok.split("=", 1)[0]
        value = tok.split("=", 1)[1] if "=" in tok else None
        if name in GLOBAL_WITH_VALUE and value is None and i < len(rest):
            value = rest[i]
            i += 1
        elif tok.startswith("-c") and len(tok) > 2 and not tok.startswith("--"):
            value = tok[2:]
        if name in ("-c", "--config-env") or (tok.startswith("-c") and not tok.startswith("--")):
            if value is not None and names_hooks_key(value.split("=", 1)[0]):
                return True
    if i >= len(rest):
        return False
    sub, args = rest[i], rest[i + 1:]
    if sub == "commit-tree":
        return True
    if any(is_no_verify(a) for a in args):
        return True
    if sub == "commit":
        return commit_skips_hooks(args)
    if sub == "config":
        return config_breaks_hooks(args)
    return False


def is_blocked(command: str) -> bool:
    if not command or not re.search(r"\bgit\b|GIT_CONFIG", command):
        return False
    try:
        tokens = tokenize(command)
    except ValueError:
        # Unbalanced quotes: fail closed on anything that names a bypass.
        low = command.lower()
        return (NO_VERIFY[:NO_VERIFY_MIN] in low or HOOKS_KEY in low
                or "commit-tree" in low or re.search(r"\bcommit\b.*\s-[a-z]*n", low) is not None)
    for seg in segments(tokens):
        if segment_blocked(seg):
            return True
    # A quoted string may itself be a command (`bash -c "git commit -n"`).
    for tok in tokens:
        if " " in tok and re.search(r"\bgit\b|GIT_CONFIG", tok) and tok != command:
            if is_blocked(tok):
                return True
    return False


def emit(blocked: bool, mode: str) -> int:
    """Write the verdict in the harness's shape and return the exit code."""
    if mode == "antigravity":
        json.dump({"decision": "deny", "reason": REASON} if blocked else {}, sys.stdout)
        sys.stdout.write("\n")
        return 0
    if mode == "claude":
        if blocked:
            sys.stderr.write(REASON + "\n")
            return 2
        return 0
    if blocked:
        payload = {
            "permission": "deny",
            "user_message": REASON,
            "agent_message": REASON,
            "decision": "deny",
            "reason": REASON,
        }
    else:
        payload = {"permission": "allow"}
    json.dump(payload, sys.stdout)
    sys.stdout.write("\n")
    return 0


def main() -> int:
    args = sys.argv[1:]
    mode = "claude" if "--claude" in args else "antigravity" if "--antigravity" in args else "cursor"
    raw = sys.stdin.read()
    if not raw.strip():
        return emit(False, mode)
    try:
        data = json.loads(raw)
    except json.JSONDecodeError:
        return emit(True, mode)  # unreadable input: fail closed

    return emit(is_blocked(extract_command(data)), mode)


if __name__ == "__main__":
    raise SystemExit(main())
