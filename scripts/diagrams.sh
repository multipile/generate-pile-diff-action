#!/usr/bin/env bash
# Shows the diagrams the pull request's change touches: draws each with
# pile, and adds a section that names each one and shows it. Runs in the
# repository to read.
#
# A diagram is touched when the pull request adds it, edits it, or changes
# something it shows (pile diagram list --since): a pile, and, from a pile
# that says so in the diagram's touched, any other node or a link. An
# edited one is drawn from its first version to its second; one that shows
# what changed, with those boxes and lines marked; an added one as it is.
#
# A pile that says what a diagram misses, the nodes and links it should
# show and does not draw, has them said under the diagram. A diagram that
# misses something is shown for that alone, as it is.
#
# MODE is how they are shown:
# - none shows none.
# - branch draws each as a picture, an edited one as an animation, commits
#   the pictures to BRANCH in this repository through the API, and links
#   each from the commit that holds it, so a later push changes no older
#   comment. It needs contents: write, which a fork's pull request does not
#   get: then the section names the diagrams and says why they are not
#   shown. The section is added to MARKDOWN, which the comment, the job
#   summary and the prompt are made of.
# - mermaid draws each as Mermaid, which GitHub draws where the comment is
#   read, so nothing is committed. The section goes to diagrams.md beside
#   MARKDOWN, for the comment and the job summary, and only its captions to
#   diagram-captions.md, for the prompt. It needs a pile that draws Mermaid.
#
# BASE is the revision the pull request is compared with, and MARKDOWN pile
# gitdiff's Markdown. Needs GH_TOKEN, GITHUB_REPOSITORY and
# GITHUB_EVENT_PATH. Sets the step outputs diagrams (how many);
# diagrams-url (the commit the pictures are in, if any) in branch mode; and
# diagrams-file and captions-file (the two files) in mermaid mode, when
# there is a diagram to show.
set -euo pipefail
mode=${MODE:-none}
branch=${BRANCH:-multipile/assets}
# The first pile whose pile diagram render takes --as mermaid.
mermaid_pile=0.2.0
case "$mode" in
  none) echo "diagrams=0" >> "${GITHUB_OUTPUT:-/dev/null}"; exit 0 ;;
  branch)
    case "$branch" in
      '' | -* | *..* | *' '* | *[\"\\]*) echo "::error::$branch cannot be a branch's name"; exit 1 ;;
    esac
    ;;
  mermaid)
    if ! pile diagram render --help 2>&1 | grep -q mermaid; then
      version=$(pile version --format text 2> /dev/null | awk 'NR == 1 { print $2 }' || true)
      echo "::error::diagrams: mermaid needs pile $mermaid_pile or later, whose pile diagram render draws Mermaid, and this is pile ${version:-of an unknown version}: set pile-version to $mermaid_pile or later"
      exit 1
    fi
    ;;
  *) echo "::error::diagrams is none, branch or mermaid, not $mode"; exit 1 ;;
esac

# A file of an earlier run in this job is not this run's.
out=$(dirname "$MARKDOWN")
diagrams_file=$out/diagrams.md
captions_file=$out/diagram-captions.md
rm -f "$diagrams_file" "$captions_file"

since=$(git merge-base "$BASE" HEAD)
work=$(mktemp -d)
pile diagram list --since "$since" --format json > "$work/list.json"
jq -c '.result.diagrams[] | select(.change == "added" or .change == "edited" or .change == "piles"
    or (.change == null and ((.misses // []) | length) > 0))' \
  "$work/list.json" > "$work/touched.jsonl"
count=$(wc -l < "$work/touched.jsonl" | tr -d ' ')
echo "diagrams=$count" >> "${GITHUB_OUTPUT:-/dev/null}"
if [ "$count" = 0 ]; then
  echo "::notice::the pull request touches no diagram"
  exit 0
fi

# Names and paths come from pile's answer about files the pull request
# wrote, so they go in code spans, cleaned of what would end one.
# shellcheck disable=SC2016 # The backticks are Markdown, not shell.
code() { printf '`%s`' "$(tr -d '`\r\n' <<< "$1")"; }
# A list of references, each in a code span of its own: a link has spaces
# in it, and a pile's @name outside one would mention a user.
# shellcheck disable=SC2016 # The backticks are jq's, not shell.
codes() { jq -r --arg field "$1" '.[$field] | map("`" + gsub("[`\r\n]"; "") + "`") | join(", ")' <<< "$d"; }
# The caption of the diagram $d: its name, its file, and how the pull
# request touches it.
caption() {
  local name path change what
  name=$(jq -r .name <<< "$d")
  path=$(jq -r .path <<< "$d")
  change=$(jq -r .change <<< "$d")
  case "$change" in
    added) what="added by this pull request" ;;
    edited) what="edited: from the base to this pull request" ;;
    piles)
      # touched holds every reference, links too. An older pile gives the
      # piles alone.
      if jq -e '.touched | type == "array"' <<< "$d" > /dev/null; then
        what="shows what this pull request changed: $(codes touched)"
      else
        what="shows piles this pull request changed: $(jq -r '.piles | join(", ")' <<< "$d" | tr -d '`\r\n')"
      fi
      ;;
    *) what="not changed by this pull request" ;;
  esac
  echo "**$(code "$name")** in $(code "$path"), $what"
}
# What the diagram $d misses, with a blank line after it, if anything.
misses() {
  if jq -e '(.misses // []) | length > 0' <<< "$d" > /dev/null; then
    echo "It misses $(codes misses), which the diagram should show."
    echo
  fi
}

if [ "$mode" = mermaid ]; then
  # Each diagram's part of diagrams.md, and of diagram-captions.md, in
  # files named by its place in the list: in full, and as its caption alone
  # for when the comment has no room for it.
  n=0
  while IFS= read -r d; do
    n=$((n + 1))
    handle=$(jq -r .handle <<< "$d")
    change=$(jq -r .change <<< "$d")
    { caption; echo; misses; } > "$work/$n.caption.md"
    cp "$work/$n.caption.md" "$work/$n.short.md"
    if pile diagram render "$handle" --since "$since" --as mermaid --format json > "$work/$n.json" &&
      jq -e '.ok == true and (.result.mermaid | type == "string")' "$work/$n.json" > /dev/null; then
      # A fence longer than any run of backticks in the Mermaid, so none
      # can end it. Mermaid has no use for a carriage return.
      fence=$(jq -r '[.result.mermaid | scan("`+") | length] + [2] | max + 1 | "`" * .' "$work/$n.json")
      # Markdown's own marks in it are escaped: a legend that starts with
      # ~ would not be read as italics.
      legend=$(jq -r '.result.legend // "" | gsub("[_\r\n]"; "") | gsub("(?<c>[~*\\\\`])"; "\\\(.c)")' "$work/$n.json")
      {
        echo "${fence}mermaid"
        jq -j '.result.mermaid | gsub("\r"; "") | if endswith("\n") then . else . + "\n" end' "$work/$n.json"
        echo "$fence"
        echo
        if [ -n "$legend" ]; then
          echo "_${legend}_"
          echo
        fi
      } > "$work/$n.body.md"
    else
      said=$(jq -r '.error.message // empty' "$work/$n.json" 2> /dev/null || true)
      echo "::warning::pile could not draw the diagram $handle: $said"
      {
        if [ -n "$said" ]; then
          echo "_pile could not draw this diagram:_ $(code "$said")"
        else
          echo "_pile could not draw this diagram._"
        fi
        echo
      } > "$work/$n.body.md"
      cat "$work/$n.body.md" >> "$work/$n.short.md"
      : > "$work/$n.refused"
    fi
    # A diagram shown only because it shows what changed is folded, with
    # its caption as the summary, in HTML, since a summary is not Markdown.
    if [ "$change" = piles ]; then
      # shellcheck disable=SC2016 # The backticks are Markdown, not shell.
      {
        printf '<details>\n<summary>%s</summary>\n\n' "$(caption | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' \
          -e 's/`\([^`]*\)`/<code>\1<\/code>/g' -e 's/^\*\*\(<code>[^<]*<\/code>\)\*\*/<strong>\1<\/strong>/')"
        misses
        cat "$work/$n.body.md"
        printf '</details>\n\n'
      } > "$work/$n.full.md"
    else
      cat "$work/$n.caption.md" "$work/$n.body.md" > "$work/$n.full.md"
    fi
  done < "$work/touched.jsonl"

  # The comment holds at most 65,536 characters. Each diagram is shown in
  # full, in order, while the gitdiff Markdown and diagrams.md stay under
  # the budget with every diagram after it as its caption alone; from the
  # first that does not fit, each is its caption alone. Bytes are counted,
  # never fewer than characters, so the same pull request gives the same
  # comment on every run and every runner.
  budget=60000
  # shellcheck disable=SC2016 # The backticks are Markdown, not shell.
  more_line() { printf '%s more diagram%s: run `pile diagram render --as mermaid <name>` locally\n' "$1" "$([ "$1" = 1 ] || echo s)"; }
  size() { cat "$@" | wc -c | tr -d ' '; }
  # What is there whatever fits: the gitdiff Markdown, the heading, each
  # caption, and the last line, at its longest.
  total=$(( $(size "$MARKDOWN") + $(printf '\n### Diagrams\n\n' | wc -c) + $(more_line "$count" | wc -c) ))
  for ((i = 1; i <= count; i++)); do
    total=$((total + $(size "$work/$i.short.md")))
  done
  cut=0 left=0
  {
    printf '\n### Diagrams\n\n'
    for ((i = 1; i <= count; i++)); do
      extra=$(( $(size "$work/$i.full.md") - $(size "$work/$i.short.md") ))
      if [ "$cut" = 0 ] && [ $((total + extra)) -lt "$budget" ]; then
        total=$((total + extra))
        cat "$work/$i.full.md"
      else
        cut=1
        # One pile could not draw is not counted as left out.
        [ -e "$work/$i.refused" ] || left=$((left + 1))
        cat "$work/$i.short.md"
      fi
    done
    if [ "$left" -gt 0 ]; then
      more_line "$left"
    fi
  } > "$diagrams_file"
  if [ "$left" -gt 0 ]; then
    echo "::notice::the comment has no room for $left of the diagrams, which are named only"
  fi
  {
    printf '\n### Diagrams\n\n'
    for ((i = 1; i <= count; i++)); do
      cat "$work/$i.caption.md"
    done
  } > "$captions_file"
  {
    echo "diagrams-file=$diagrams_file"
    echo "captions-file=$captions_file"
  } >> "${GITHUB_OUTPUT:-/dev/null}"
  exit 0
fi

# Draws each one: a file named by its place in the list, so no name a
# pull request wrote is ever a path.
n=0
: > "$work/drawn.tsv"
while IFS= read -r d; do
  n=$((n + 1))
  handle=$(jq -r .handle <<< "$d")
  change=$(jq -r .change <<< "$d")
  as=png
  if [ "$change" = edited ]; then as=gif; fi
  file="$work/$n.$as"
  if pile diagram render "$handle" --since "$since" --as "$as" -o "$file" --format json > "$work/$n.json"; then
    printf '%s\t%s\n' "$n" "$file" >> "$work/drawn.tsv"
  else
    echo "::warning::pile could not draw the diagram $handle: $(jq -r '.error.message // empty' "$work/$n.json" 2> /dev/null)"
  fi
done < "$work/touched.jsonl"

# Publishes the pictures as one commit on the branch: its tree holds only
# this run's pictures, under pr-<number>/<head>, and its parent is the
# branch as it is, so every earlier commit and its pictures stay.
pr=$(jq -r '.pull_request.number // "none"' "${GITHUB_EVENT_PATH:-/dev/null}" 2> /dev/null || echo none)
head=$(git rev-parse HEAD)
dir="pr-$pr/$head"
published=""
# Each API call's error is kept, so the warning says what GitHub answered.
api() { gh api "$@" 2>> "$work/api-errors.txt"; }
publish() {
  local entries="[]" n file blob parent tree commit
  while IFS=$'\t' read -r n file; do
    blob=$(base64 < "$file" | tr -d '\n' | jq -Rs '{content: ., encoding: "base64"}' |
      api "repos/$GITHUB_REPOSITORY/git/blobs" --input - --jq .sha) || return 1
    entries=$(jq -c --arg path "$dir/${file##*/}" --arg sha "$blob" \
      '. + [{path: $path, mode: "100644", type: "blob", sha: $sha}]' <<< "$entries")
  done < "$work/drawn.tsv"
  tree=$(jq -n --argjson tree "$entries" '{tree: $tree}' |
    api "repos/$GITHUB_REPOSITORY/git/trees" --input - --jq .sha) || return 1
  for _ in 1 2 3; do
    # The branch's tip, or nothing when there is no branch yet: an answer
    # that is not a commit's id is an error, and is not a parent.
    parent=$(gh api "repos/$GITHUB_REPOSITORY/git/ref/heads/$branch" --jq .object.sha 2> /dev/null || true)
    [[ $parent =~ ^[0-9a-f]{40}$ ]] || parent=""
    commit=$(jq -n --arg tree "$tree" --arg parent "$parent" --arg message "Diagrams of pull request #$pr at $head" \
      '{message: $message, tree: $tree, parents: (if $parent == "" then [] else [$parent] end)}' |
      api "repos/$GITHUB_REPOSITORY/git/commits" --input - --jq .sha) || return 1
    if [ -z "$parent" ]; then
      if api "repos/$GITHUB_REPOSITORY/git/refs" -f "ref=refs/heads/$branch" -f "sha=$commit" > /dev/null; then
        published=$commit
        return 0
      fi
    elif api -X PATCH "repos/$GITHUB_REPOSITORY/git/refs/heads/$branch" -f "sha=$commit" -F force=false > /dev/null; then
      published=$commit
      return 0
    fi
    # Another run moved the branch in between: build on where it is now.
  done
  return 1
}
reason=""
if [ -s "$work/drawn.tsv" ] && ! publish; then
  said=$(tail -n 1 "$work/api-errors.txt" 2> /dev/null | tr -d '`\r' || true)
  reason="the pictures could not be published to the branch $branch (GitHub answered: ${said:-nothing}). It needs contents: write, which a fork's pull request does not get"
  echo "::warning::$reason"
fi
echo "diagrams-url=${published:+https://github.com/$GITHUB_REPOSITORY/tree/$published/$dir}" >> "${GITHUB_OUTPUT:-/dev/null}"

# The section, with each picture under its caption.
{
  echo
  echo "### Diagrams"
  echo
  if [ -n "$reason" ]; then
    echo "_${reason}._"
    echo
  fi
  n=0
  while IFS= read -r d; do
    n=$((n + 1))
    caption
    echo
    misses
    file=$(awk -F '\t' -v n="$n" '$1 == n { print $2 }' "$work/drawn.tsv")
    if [ -n "$published" ] && [ -n "$file" ]; then
      echo "![$(jq -r .name <<< "$d" | tr -d '[]`\r\n')](https://github.com/$GITHUB_REPOSITORY/raw/$published/$dir/${file##*/})"
      echo
    fi
  done < "$work/touched.jsonl"
} >> "$MARKDOWN"
