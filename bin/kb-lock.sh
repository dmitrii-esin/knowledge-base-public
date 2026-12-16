#!/usr/bin/env bash
# kb-lock.sh
# The shared single-writer lock (AGENTS.md "Single active writer"; report 2d-6). Before this,
# write playbooks said "confirm no other tool or agent is mid-pass" with no way to check, and
# during one audit a Cursor agent committed while another session was mid-pass (D47 evidence).
#
# Usage (from repo root):
#   ./bin/kb-lock.sh acquire <loop> [--owner NAME]   # exit 3 if another writer holds it
#   ./bin/kb-lock.sh release [<loop>]                # a loop name must match the holder
#   ./bin/kb-lock.sh status                          # prints the holder, or "free"
#
# Stale locks are taken over: a lock held by a process (pid > 0) is stale once the process is
# gone; an agent's lock (pid 0, the default from a playbook) is stale after KB_LOCK_TTL seconds
# (default 10800, three hours). The lock lives in the gitignored .kb-state/ and never enters git.
# Standalone on purpose: playbooks may not depend on bin/kb (smoke A3).

# -h/--help prints this header and exits before any action.
case "${1:-}" in -h|--help|"") awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0 ;; esac

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCK_DIR="$REPO_ROOT/.kb-state/writer.lock.d"
INFO="$LOCK_DIR/info"
TTL="${KB_LOCK_TTL:-10800}"

field() { sed -n "s/^$1=//p" "$INFO" 2>/dev/null | head -1; }

held() {
    # 0 when a live lock exists; a stale one is removed and reported as free.
    [ -d "$LOCK_DIR" ] || return 1
    local pid started now
    pid="$(field pid)"; started="$(field started)"; now="$(date +%s)"
    if [ -n "$pid" ] && [ "$pid" != "0" ]; then
        kill -0 "$pid" 2>/dev/null && return 0
    elif [ -n "$started" ] && [ $((now - started)) -lt "$TTL" ]; then
        return 0
    fi
    rm -f "$INFO"; rmdir "$LOCK_DIR" 2>/dev/null || true
    return 1
}

describe() {
    local started now
    started="$(field started)"; now="$(date +%s)"
    printf '%s (owner %s, pid %s, %s min ago)' "$(field loop)" "$(field owner)" "$(field pid)" \
        "$(( (now - ${started:-$now}) / 60 ))"
}

cmd="$1"; shift
case "$cmd" in
    acquire)
        loop="${1:?usage: kb-lock.sh acquire <loop> [--owner NAME]}"; shift
        owner="agent"; pid=0
        while [ $# -gt 0 ]; do
            case "$1" in
                --owner) owner="${2:?--owner needs a name}"; shift 2 ;;
                --pid) pid="${2:?--pid needs a number}"; shift 2 ;;
                *) echo "kb-lock: unknown argument: $1" >&2; exit 2 ;;
            esac
        done
        mkdir -p "$REPO_ROOT/.kb-state"
        held || true
        if ! mkdir "$LOCK_DIR" 2>/dev/null; then
            echo "kb-lock: refused. Another writer is mid-pass: $(describe)." >&2
            echo "  Wait for it, or if it is dead: ./bin/kb-lock.sh release" >&2
            exit 3
        fi
        printf 'loop=%s\nowner=%s\npid=%s\nstarted=%s\n' "$loop" "$owner" "$pid" "$(date +%s)" > "$INFO"
        echo "kb-lock: held for $loop."
        ;;
    release)
        if ! held; then
            echo "kb-lock: free (nothing to release)."
            exit 0
        fi
        if [ -n "${1:-}" ] && [ "$(field loop)" != "$1" ]; then
            echo "kb-lock: refused. The lock belongs to $(describe), not $1." >&2
            exit 3
        fi
        rm -f "$INFO"; rmdir "$LOCK_DIR" 2>/dev/null || true
        echo "kb-lock: released."
        ;;
    status)
        if held; then echo "held: $(describe)"; else echo "free"; fi
        ;;
    *)
        echo "kb-lock: unknown command: $cmd (acquire, release, status)" >&2
        exit 2
        ;;
esac
