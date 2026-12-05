#!/usr/bin/env bash
# Checks what scripts/diagrams.sh writes, for each answer pile diagram list
# --since and pile diagram render can give, in each mode that draws: the
# section added to the Markdown in branch mode, and diagrams.md, its
# captions and the prompt in mermaid mode. It runs the script with a pile
# that gives a written answer, draws an empty picture and writes Mermaid of
# its own, and a gh that takes every call, so it needs neither a pile nor
# GitHub.
#
# Usage: test/diagrams.sh [branch | mermaid]   (both when none is given)
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
script=$here/scripts/diagrams.sh
modes=${1:-branch mermaid}
case "$modes" in
  branch | mermaid | 'branch mermaid') ;;
  *) echo "usage: test/diagrams.sh [branch | mermaid]" >&2; exit 2 ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir "$work/bin" "$work/repo"
cat > "$work/bin/pile" << 'STUB'
#!/usr/bin/env bash
# pile diagram list gives the answer in $LIST. pile diagram render writes
# an empty picture to the file -o names, or, --as mermaid, answers with
# Mermaid of its own and writes no file: PAD more bytes of it, a run of
# backticks for the diagram ticks, no legend for new, and a refusal for
# refused. With OLD set, it is a pile that does not draw Mermaid.
echo "pile $*" >> "$CALLS"
case "$1 $2" in
  "version --format") echo "pile 0.1.18"; exit 0 ;;
esac
case "$2" in
  list) cat "$LIST" ;;
  render)
    shift 2
    as="" out="" handle=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --help)
          echo "Usage: pile diagram render [--since <revision>] [--as html|png|gif${OLD:-|mermaid}] [-o <file>] <diagram>"
          exit 0
          ;;
        --as) as=$2; shift ;;
        -o) out=$2; shift ;;
        --since | --format) shift ;;
        *) handle=$1 ;;
      esac
      shift
    done
    if [ "$as" != mermaid ]; then
      : > "$out"
      echo '{"ok": true}'
      exit 0
    fi
    if [ -n "$OLD" ] || [ -n "$out" ]; then
      echo '{"ok": false, "error": {"code": "usage", "message": "not so"}}'
      exit 1
    fi
    if [ "$handle" = refused ]; then
      echo '{"ok": false, "error": {"code": "diagram-invalid", "message": "the box web stands for nothing"}}'
      exit 1
    fi
    text=$(printf 'flowchart LR\n  web["%s"] --> billing\n' "$handle")
    if [ "$handle" = ticks ]; then text+=$'\n  note["````"]'; fi
    if [ "${PAD:-0}" -gt 0 ]; then text+=$'\n'"%% $(head -c "$PAD" /dev/zero | tr '\0' x)"; fi
    legend="+ added · − removed · ~ changed" marks='["added","removed","changed"]'
    if [ "$handle" = new ]; then legend="" marks='[]'; fi
    jq -n --arg mermaid "$text"$'\n' --arg legend "$legend" --argjson marks "$marks" \
      '{ok: true, result: {as: "mermaid", mermaid: $mermaid, marks: $marks, legend: $legend, dropped: [], out: null}}'
    ;;
esac
STUB
cat > "$work/bin/gh" << 'STUB'
#!/usr/bin/env bash
# Every call is answered with one id, as a blob's, a tree's, a commit's
# and the branch's.
echo "gh $*" >> "$CALLS"
case " $* " in *" --input "*) cat > /dev/null ;; esac
echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
STUB
chmod +x "$work/bin/pile" "$work/bin/gh"

git -C "$work/repo" init --quiet --initial-branch main
git -C "$work/repo" -c user.name=test -c user.email=test@example.com \
  commit --quiet --allow-empty -m "A repository"
head=$(git -C "$work/repo" rev-parse HEAD)
echo '{"pull_request": {"number": 7}}' > "$work/event.json"
pictures="https://github.com/owner/name/raw/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/pr-7/$head"
# The Markdown pile gitdiff gave, as it starts.
gitdiff=$'<!-- pile gitdiff -->\n## Piles\n'

failed=0
# run <mode> <the diagrams of pile's answer> [<env>...]: runs the script
# in the repository, with the Markdown, the step outputs, the log and each
# call to pile and gh in files of $work. It fails as the script does.
run() {
  local mode=$1 diagrams=$2
  shift 2
  printf '{"ok": true, "result": {"diagrams": %s}}\n' "$diagrams" > "$work/list.json"
  printf '%s' "$gitdiff" > "$work/markdown.md"
  : > "$work/output"
  : > "$work/calls"
  (cd "$work/repo" && env PATH="$work/bin:$PATH" LIST="$work/list.json" CALLS="$work/calls" OLD="" PAD=0 \
    MODE="$mode" BASE=main MARKDOWN="$work/markdown.md" GH_TOKEN=none GITHUB_REPOSITORY=owner/name \
    GITHUB_EVENT_PATH="$work/event.json" GITHUB_OUTPUT="$work/output" "$@" "$script" > "$work/log" 2>&1)
}
pass() { echo "ok: $1"; }
fail() {
  echo "not ok: $1"
  failed=1
}

# check <name> <the diagrams of pile's answer> <how many are shown>: the
# section the script writes in branch mode is the one on stdin.
check() {
  local name=$1 diagrams=$2 count=$3
  cat > "$work/expected.md"
  if ! run branch "$diagrams"; then
    fail "$name: the script failed"
    cat "$work/log"
  elif ! diff "$work/expected.md" <(tail -c +$((${#gitdiff} + 1)) "$work/markdown.md"); then
    fail "$name: the section is not the expected one"
  elif ! grep -qx "diagrams=$count" "$work/output"; then
    fail "$name: the output diagrams is not $count"
    cat "$work/output"
  else
    pass "$name"
  fi
}

# One diagram of the answer: <name> <change, as JSON> <more fields>.
diagram() {
  printf '{"name": "%s", "handle": "%s", "path": ":/.pile/diagrams/%s.diagram", "change": %s%s}' \
    "$1" "$1" "$1" "$2" "${3:+, $3}"
}

if [[ " $modes " == *" branch "* ]]; then

check "touched lists piles, nodes and links, and misses are said" "[$(diagram shop '"piles"' \
  '"piles": ["@web"], "touched": ["@web", "external:bank", "@web relies-on @billing"], "misses": ["@orders", "@orders relies-on @billing"]')]" 1 << EOF_

### Diagrams

**\`shop\`** in \`:/.pile/diagrams/shop.diagram\`, shows what this pull request changed: \`@web\`, \`external:bank\`, \`@web relies-on @billing\`

It misses \`@orders\`, \`@orders relies-on @billing\`, which the diagram should show.

![shop]($pictures/1.png)

EOF_

check "an older pile, with neither field, is shown as before" "[$(diagram shop '"piles"' \
  '"piles": ["@web", "@billing"]'), $(diagram flow '"edited"' '"piles": []'), $(diagram new '"added"' '"piles": []'), $(diagram gone '"removed"' '"piles": []'), $(diagram same null '"piles": []')]" 3 << EOF_

### Diagrams

**\`shop\`** in \`:/.pile/diagrams/shop.diagram\`, shows piles this pull request changed: @web, @billing

![shop]($pictures/1.png)

**\`flow\`** in \`:/.pile/diagrams/flow.diagram\`, edited: from the base to this pull request

![flow]($pictures/2.gif)

**\`new\`** in \`:/.pile/diagrams/new.diagram\`, added by this pull request

![new]($pictures/3.png)

EOF_

check "empty misses say nothing" "[$(diagram shop '"piles"' \
  '"piles": ["@web"], "touched": ["@web"], "misses": []'), $(diagram same null '"piles": [], "touched": [], "misses": []')]" 1 << EOF_

### Diagrams

**\`shop\`** in \`:/.pile/diagrams/shop.diagram\`, shows what this pull request changed: \`@web\`

![shop]($pictures/1.png)

EOF_

check "a diagram that misses something is shown, unless it is removed" "[$(diagram same null \
  '"piles": [], "touched": [], "misses": ["@orders"]'), $(diagram flow '"edited"' '"piles": [], "misses": ["@orders"]'), $(diagram gone '"removed"' '"piles": [], "misses": ["@orders"]')]" 2 << EOF_

### Diagrams

**\`same\`** in \`:/.pile/diagrams/same.diagram\`, not changed by this pull request

It misses \`@orders\`, which the diagram should show.

![same]($pictures/1.png)

**\`flow\`** in \`:/.pile/diagrams/flow.diagram\`, edited: from the base to this pull request

It misses \`@orders\`, which the diagram should show.

![flow]($pictures/2.gif)

EOF_

# shellcheck disable=SC2016 # The backticks are the answer's, not shell.
check "a reference cannot end its code span" "[$(diagram shop '"piles"' \
  '"piles": [], "touched": ["@we`b"], "misses": ["@or`ders\n"]')]" 1 << EOF_

### Diagrams

**\`shop\`** in \`:/.pile/diagrams/shop.diagram\`, shows what this pull request changed: \`@web\`

It misses \`@orders\`, which the diagram should show.

![shop]($pictures/1.png)

EOF_

check "no diagram touched adds no section" "[$(diagram same null '"piles": []')]" 0 << EOF_
EOF_

fi

# shellcheck disable=SC2016 # The backticks are Markdown, not shell.
if [[ " $modes " == *" mermaid "* ]]; then

# The mermaid mode. diagrams.md and the captions are beside the Markdown.
md=$work/diagrams.md
captions=$work/diagram-captions.md
# The prompt render.sh makes of the Markdown and the captions.
prompt() {
  (cd "$work/repo" && RUNNER_TEMP="$work/tmp" GITHUB_OUTPUT=/dev/null GITHUB_EVENT_PATH="$work/event.json" \
    MARKDOWN="$work/markdown.md" DIAGRAM_CAPTIONS="$captions" "$here/scripts/render.sh" > /dev/null 2>&1)
  cat "$work/tmp/pile-gitdiff/prompt.md"
}
legend="_+ added · − removed · \\~ changed_"

four="[$(diagram shop '"piles"' '"piles": ["@web"], "touched": ["@web", "external:bank", "@web relies-on @billing"], "misses": ["@orders"]'), \
$(diagram flow '"edited"' '"piles": []'), $(diagram new '"added"' '"piles": []'), $(diagram refused '"added"' '"piles": []'), \
$(diagram gone '"removed"' '"piles": []')]"
name="mermaid: each diagram is a block, and one shown for what it shows is folded"
cat > "$work/expected.md" << EOF_

### Diagrams

<details>
<summary><strong><code>shop</code></strong> in <code>:/.pile/diagrams/shop.diagram</code>, shows what this pull request changed: <code>@web</code>, <code>external:bank</code>, <code>@web relies-on @billing</code></summary>

It misses \`@orders\`, which the diagram should show.

\`\`\`mermaid
flowchart LR
  web["shop"] --> billing
\`\`\`

$legend

</details>

**\`flow\`** in \`:/.pile/diagrams/flow.diagram\`, edited: from the base to this pull request

\`\`\`mermaid
flowchart LR
  web["flow"] --> billing
\`\`\`

$legend

**\`new\`** in \`:/.pile/diagrams/new.diagram\`, added by this pull request

\`\`\`mermaid
flowchart LR
  web["new"] --> billing
\`\`\`

**\`refused\`** in \`:/.pile/diagrams/refused.diagram\`, added by this pull request

_pile could not draw this diagram:_ \`the box web stands for nothing\`

EOF_
if ! run mermaid "$four"; then
  fail "$name: the script failed"
  cat "$work/log"
elif ! diff "$work/expected.md" "$md"; then
  fail "$name: diagrams.md is not the expected one"
elif ! grep -qx "diagrams=4" "$work/output" || ! grep -qx "diagrams-file=$md" "$work/output" ||
  ! grep -qx "captions-file=$captions" "$work/output" || grep -q diagrams-url "$work/output"; then
  fail "$name: the outputs are not the expected ones"
  cat "$work/output"
elif [ "$(cat "$work/markdown.md")" != "${gitdiff%$'\n'}" ]; then
  fail "$name: the Markdown changed"
else
  pass "$name"
fi

name="mermaid: nothing is committed, and no picture is written"
if grep -q '^gh ' "$work/calls"; then
  fail "$name: gh was called"
  grep '^gh ' "$work/calls"
elif grep '^pile diagram render' "$work/calls" | grep -v -- '--help' | grep -qv -- '--as mermaid'; then
  fail "$name: a diagram was drawn as something else"
elif grep -q -- ' -o ' "$work/calls"; then
  fail "$name: pile was asked to write a file"
elif [ "$(git -C "$work/repo" rev-parse HEAD)" != "$head" ] || [ -n "$(git -C "$work/repo" status --porcelain)" ]; then
  fail "$name: the repository changed"
else
  pass "$name"
fi

name="mermaid: the prompt has the captions, and no Mermaid"
prompt > "$work/prompt.md"
if grep -q 'mermaid\|flowchart\|<details>' "$work/prompt.md"; then
  fail "$name: the prompt holds Mermaid"
elif ! grep -qxF '**`flow`** in `:/.pile/diagrams/flow.diagram`, edited: from the base to this pull request' "$work/prompt.md" ||
  ! grep -qxF 'It misses `@orders`, which the diagram should show.' "$work/prompt.md" ||
  ! grep -qF '**`refused`**' "$work/prompt.md"; then
  fail "$name: the prompt lacks a caption"
else
  pass "$name"
fi

name="mermaid: the same pull request gives the same bytes"
cp "$md" "$work/first.md"
if run mermaid "$four" && cmp -s "$work/first.md" "$md"; then
  pass "$name"
else
  fail "$name: the second run wrote another diagrams.md"
fi

name="mermaid: a fence is longer than any run of backticks"
if run mermaid "[$(diagram ticks '"added"' '"piles": []')]" && grep -qx '`````mermaid' "$md" &&
  [ "$(grep -cx '`````' "$md")" = 1 ]; then
  pass "$name"
else
  fail "$name"
  cat "$md" "$work/log"
fi

name="mermaid: past the budget, diagrams keep their captions and are counted"
many="[$(diagram one '"added"' '"piles": []'), $(diagram two '"edited"' '"piles": []'), \
$(diagram three '"piles"' '"piles": ["@web"], "touched": ["@web"]'), $(diagram four '"added"' '"piles": []')]"
if ! run mermaid "$many" PAD=25000; then
  fail "$name: the script failed"
  cat "$work/log"
elif [ "$(tail -n 1 "$md")" != '2 more diagrams: run `pile diagram render --as mermaid <name>` locally' ]; then
  fail "$name: the last line is not the count"
  tail -n 3 "$md"
elif [ "$(grep -c '^```mermaid$' "$md")" != 2 ] || ! grep -qxF '**`three`** in `:/.pile/diagrams/three.diagram`, shows what this pull request changed: `@web`' "$md" ||
  ! grep -qxF '**`four`** in `:/.pile/diagrams/four.diagram`, added by this pull request' "$md"; then
  fail "$name: not the first two in full and the captions of the rest"
elif [ "$(cat "$work/markdown.md" "$md" | wc -c)" -ge 60000 ]; then
  fail "$name: the comment is over the budget"
else
  pass "$name"
fi

name="mermaid: a pile that does not draw Mermaid fails, and says which it needs"
if run mermaid "[$(diagram new '"added"' '"piles": []')]" OLD=1; then
  fail "$name: the script did not fail"
elif ! grep -q '^::error::diagrams: mermaid needs pile .* or later.*this is pile 0.1.18' "$work/log"; then
  fail "$name: no error names the version"
  cat "$work/log"
elif grep -q '^pile diagram list' "$work/calls"; then
  fail "$name: it read the diagrams first"
else
  pass "$name"
fi

name="mermaid: no diagram touched writes no file"
if run mermaid "[$(diagram same null '"piles": []')]" && [ ! -e "$md" ] && [ ! -e "$captions" ] &&
  grep -qx diagrams=0 "$work/output" && ! grep -q diagrams-file "$work/output"; then
  pass "$name"
else
  fail "$name"
fi

fi

exit "$failed"
