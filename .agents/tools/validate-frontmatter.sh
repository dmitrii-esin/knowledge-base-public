#!/usr/bin/env bash
# validate-frontmatter.sh
# Structural audit of frontmatter fields for wiki nodes and maps.
# Uses `set -uo` (no `-e`) so field failures accumulate into FAIL instead of aborting early.

set -uo pipefail

TARGET="${1:-wiki}"
FAIL=0

echo "Running frontmatter validation on $TARGET..."

VALID_STATUS='verified|claimed|speculative'
VALID_TYPE='entity|concept|source|log|index|map|prompt|meta'
VALID_AUTHOR='me|me-rewrite|ai|other'

# Extract a field value from the opening YAML frontmatter block only.
fm_field() {
    local file="$1" field="$2"
    awk -v field="$field" '
        NR == 1 && $0 == "---" { fm = 1; next }
        fm && $0 == "---" { exit }
        fm {
            if ($0 ~ ("^" field ":[[:space:]]*")) {
                sub("^[^:]+:[[:space:]]*", "", $0)
                sub(/[[:space:]]+$/, "", $0)
                gsub(/^["'\'']|["'\'']$/, "", $0)
                print
                exit
            }
        }
    ' "$file"
}

has_frontmatter() {
    local file="$1"
    [ "$(head -n1 "$file")" = "---" ]
}

# YAML-PARSE: catch frontmatter no YAML reader can load. fm_field above is an awk
# regex, not a parser, so it silently truncates a value and passes. The sharp case
# is an unquoted scalar containing a colon followed by a space (for example
# "title: Kafka: a System"), which YAML reads as a nested mapping key and rejects
# with "mapping values are not allowed here"; Obsidian Properties, Bases and
# Dataview then see NO frontmatter at all on that node.
# Dependency-free: no YAML library is required or assumed.
check_yaml_parseable() {
    local f="$1"
    awk -v file="$f" '
        BEGIN { sq = sprintf("%c", 39); dq = sprintf("%c", 34); bad = 0 }
        NR == 1 && $0 == "---" { fm = 1; next }
        fm && $0 == "---" { exit }
        fm {
            if ($0 ~ /^[[:space:]]*#/) next
            if ($0 ~ /^[[:space:]]*$/) next
            if ($0 ~ /^[[:space:]]*-/) next
            if ($0 !~ /^[[:space:]]*[A-Za-z_][A-Za-z0-9_.-]*:/) next
            value = $0
            sub(/^[[:space:]]*[A-Za-z_][A-Za-z0-9_.-]*:[[:space:]]*/, "", value)
            sub(/[[:space:]]+$/, "", value)
            if (value == "") next
            first = substr(value, 1, 1)
            if (first == dq || first == sq) next
            if (first == "[" || first == "{") next
            if (index(value, ": ") > 0) {
                printf "FAIL: Unquoted frontmatter value contains a colon-space (YAML reads it as a nested key) in: %s\n", file
                printf "      line: %s\n", $0
                printf "      Fix: wrap the value in double quotes.\n"
                bad = 1
                exit
            }
        }
        END { exit(bad) }
    ' "$f"
}

check_wiki_file() {
    local f="$1" kind="$2"
    local id title type status created

    if ! has_frontmatter "$f"; then
        echo "FAIL: $f has no opening YAML frontmatter"
        FAIL=1
        return
    fi

    check_yaml_parseable "$f" || FAIL=1

    id="$(fm_field "$f" id)"
    title="$(fm_field "$f" title)"
    type="$(fm_field "$f" type)"
    status="$(fm_field "$f" status)"
    created="$(fm_field "$f" created)"

    [ -n "$id" ] || { echo "FAIL: Missing id in: $f"; FAIL=1; }
    [ -n "$title" ] || { echo "FAIL: Missing title in: $f"; FAIL=1; }
    [ -n "$type" ] || { echo "FAIL: Missing type in: $f"; FAIL=1; }
    [ -n "$created" ] || { echo "FAIL: Missing created in: $f"; FAIL=1; }

    if [ "$kind" = "meta" ]; then
        # Retired wiki/meta/ path (schema 1.7.0). If those files ever reappear,
        # they may omit status; type: meta is still forbidden under live wiki/.
        echo "FAIL: $f is under retired wiki/meta/; ledgers belong under docs/, never wiki/meta/"
        FAIL=1
        return
    fi

    if [ "$kind" = "node" ] || [ "$kind" = "map" ]; then
        if [ "$type" = "meta" ]; then
            echo "FAIL: type: meta is not valid inside wiki/ ($f); use concept/entity/source/prompt or map/index/log"
            FAIL=1
        fi
    fi

    # status is optional (schema 3.0); validate the enum only when present.
    if [ -n "$status" ] && ! printf '%s' "$status" | grep -Eq "^($VALID_STATUS)$"; then
        echo "FAIL: Invalid status enum in: $f ($status)"
        FAIL=1
    fi
    if [ -n "$type" ] && ! printf '%s' "$type" | grep -Eq "^($VALID_TYPE)$"; then
        echo "FAIL: Invalid type enum in: $f ($type)"
        FAIL=1
    fi
    if [ "$kind" = "node" ]; then
        local author
        author="$(fm_field "$f" author)"
        if [ -z "$author" ]; then
            echo "FAIL: Missing author in: $f"
            FAIL=1
        elif ! printf '%s' "$author" | grep -Eq "^($VALID_AUTHOR)$"; then
            echo "FAIL: Invalid author enum in: $f ($author; expected me|me-rewrite|ai|other)"
            FAIL=1
        fi
    fi
}

while IFS= read -r -d '' f; do
    check_wiki_file "$f" node
done < <(find "$TARGET/nodes" -type f -name '*.md' -print0 2>/dev/null)

while IFS= read -r -d '' f; do
    check_wiki_file "$f" map
done < <(find "$TARGET/maps" -type f -name '*.md' -print0 2>/dev/null)

# Node, hub, skill, and command rules (D89). Standard library only: until 2026-10-04 this block
# needed PyYAML, skipped itself with a WARNING when it was missing (it is missing on the
# human's Mac), and the PASS line below still named skills and commands as checked.
if command -v python3 >/dev/null 2>&1; then
    python3 - "$TARGET" <<'PY' || FAIL=1
import glob, os, re, sys

target = sys.argv[1]
fail = 0

def frontmatter(path):
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().split("\n")
    except OSError:
        return None
    if not lines or lines[0].strip() != "---":
        return None
    fields, key = {}, None
    for line in lines[1:]:
        if line.strip() == "---":
            return fields
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_-]*):[ \t]*(.*)$", line)
        if m:
            key, value = m.group(1), m.group(2).strip()
            if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                value = value[1:-1]
            fields[key] = value
        elif key and line.startswith((" ", "\t")) and line.strip():
            # continuation of a folded or block scalar (description: >)
            fields[key] = (fields[key] + " " + line.strip()).strip()
    return None  # no closing ---

def bad(msg):
    global fail
    print("FAIL: " + msg)
    fail = 1

ID_NODE = re.compile(r"^[0-9]{4}-[0-9]{4}-[a-z0-9]+(-[a-z0-9]+)*$")
DATE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
EMPTY = ("", "[]", "''", '""')

for path in sorted(glob.glob(os.path.join(target, "nodes", "*.md"))):
    fm = frontmatter(path)
    if fm is None:
        continue  # the awk pass above already failed it
    stem = os.path.basename(path)[:-3]
    node_type = fm.get("type", "")
    if node_type and node_type not in ("concept", "entity", "source", "prompt"):
        bad(f"{path} type '{node_type}' is not a node type (concept, entity, source, prompt); hubs live in wiki/maps/, index.md, log.md")
    if fm.get("id") and fm["id"] != stem:
        bad(f"{path} id '{fm['id']}' does not match the file name '{stem}'")
    if fm.get("id") and not ID_NODE.match(fm["id"]):
        bad(f"{path} id '{fm['id']}' is not YYYY-MMDD-slug")
    if fm.get("created") and not DATE.match(fm["created"]):
        bad(f"{path} created '{fm['created']}' is not YYYY-MM-DD")
    for required in ("source", "tags"):
        if fm.get(required, "") in EMPTY:
            bad(f"{path} is missing {required}")

for path in sorted(glob.glob(os.path.join(target, "maps", "*.md"))):
    fm = frontmatter(path)
    if fm is None:
        continue
    stem = os.path.basename(path)[:-3]
    if fm.get("type") != "map":
        bad(f"{path} type '{fm.get('type', '')}' must be map")
    if fm.get("id") and fm["id"] != stem:
        bad(f"{path} id '{fm['id']}' does not match the file name '{stem}'")
    if fm.get("tags", "") in EMPTY:
        bad(f"{path} is missing tags")

for name, want in (("index.md", "index"), ("log.md", "log")):
    path = os.path.join(target, name)
    if os.path.isfile(path):
        fm = frontmatter(path)
        if fm is None:
            bad(f"{path} has no closed YAML frontmatter")
        elif fm.get("type") != want:
            bad(f"{path} type '{fm.get('type', '')}' must be {want}")

for path in sorted(glob.glob(".agents/skills/*/SKILL.md")):
    fm = frontmatter(path)
    if fm is None:
        bad(f"{path} has no closed YAML frontmatter")
        continue
    folder = os.path.basename(os.path.dirname(path))
    if fm.get("name") != folder:
        bad(f"{path} name '{fm.get('name', '')}' must equal its folder '{folder}'")
    if fm.get("description", "") in EMPTY + (">", "|", ">-", "|-"):
        bad(f"{path} description missing or empty")

for path in sorted(glob.glob(".claude/commands/*.md")):
    fm = frontmatter(path)
    if fm is None:
        bad(f"{path} has no closed YAML frontmatter")
        continue
    if fm.get("description", "") in EMPTY:
        bad(f"{path} description missing or empty")

sys.exit(fail)
PY
else
    echo "FAIL: python3 not found; node type, id, skill, and command rules did not run." >&2
    FAIL=1
fi

if [ "$FAIL" -eq 0 ]; then
    echo "PASS: frontmatter parses; status/type/author enums; node type, id, created, source, tags, author; map, index, log types; skill name and description; command description"
fi

exit $FAIL
