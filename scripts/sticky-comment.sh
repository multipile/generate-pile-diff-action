#!/usr/bin/env bash
# Keeps one comment on the pull request up to date: the comment by AUTHOR
# whose body starts with the marker is edited, and if there is none, one is
# added. A comment already the same is left alone.
#
# Usage: sticky-comment.sh <markdown file> [<marker> [<more files>...]]
# With no marker, the file's first line is the marker. With one, the marker
# is put first in the comment, unless the file starts with it already. Any
# more files follow the first in the comment, in order.
#
# Needs GH_TOKEN, GITHUB_REPOSITORY and GITHUB_EVENT_PATH. AUTHOR defaults
# to github-actions[bot], the login GITHUB_TOKEN posts as. Sets the step
# output comment-url, and prints the URL. A comment it cannot post is a
# warning, not a failure: the token of a fork's pull request cannot write.
# The warning says what GitHub answered.
set -euo pipefail

file=$1
marker=${2:-$(head -n 1 "$file")}
shift $(($# < 2 ? $# : 2))
author=${AUTHOR:-github-actions[bot]}
case "$marker" in
  '<!--'*'-->') ;;
  *) echo "::error::the marker must be an HTML comment, <!-- ... -->: $marker"; exit 1 ;;
esac
if [[ $marker == *[\"\\]* ]]; then
  echo "::error::the marker may not hold a quote or a backslash: $marker"
  exit 1
fi

body=$(mktemp)
if [ "$(head -n 1 "$file")" = "$marker" ]; then
  cat "$file" "$@" > "$body"
else
  { echo "$marker"; cat "$file" "$@"; } > "$body"
fi

pr=$(jq -r '.pull_request.number // empty' "${GITHUB_EVENT_PATH:-/dev/null}" 2> /dev/null || true)
if [ -z "$pr" ]; then
  echo "::notice::this is not a pull request, so no comment is posted"
  exit 0
fi

# gh's error, such as "gh: Resource not accessible by integration (HTTP
# 403)", is kept, so the warning can give the status and GitHub's message.
errors=$(mktemp)
warn() {
  local said status
  said=$(grep -v '^[[:space:]]*$' "$errors" | tail -n 1 | tr -d '\r' || true)
  said=${said#gh: }
  status=$(sed -n 's/.*(HTTP \([0-9][0-9][0-9]\))$/\1/p' <<< "$said")
  said=${said% (HTTP *}
  echo "::warning::could not $1 the comment on pull request #$pr: GitHub answered ${status:+HTTP $status, }${said:-nothing}. The token needs pull-requests: write, which a fork's pull request does not get"
  exit 0
}

found=$(gh api --paginate "repos/$GITHUB_REPOSITORY/issues/$pr/comments" \
  --jq ".[] | select(.user.login == \"$author\" and (.body | startswith(\"$marker\"))) | [.id, .html_url] | @tsv" 2> "$errors" |
  sed -n 1p) || warn read
id=${found%%$'\t'*}
url=${found#*$'\t'}

if [ -n "$found" ]; then
  old=$(gh api "repos/$GITHUB_REPOSITORY/issues/comments/$id" --jq .body 2> "$errors") || warn read
  if [ "$old" = "$(cat "$body")" ]; then
    echo "::notice::the comment is up to date: $url"
  else
    url=$(gh api --method PATCH "repos/$GITHUB_REPOSITORY/issues/comments/$id" \
      -F "body=@$body" --jq .html_url 2> "$errors") || warn edit
    echo "::notice::edited the comment: $url"
  fi
else
  url=$(gh api --method POST "repos/$GITHUB_REPOSITORY/issues/$pr/comments" \
    -F "body=@$body" --jq .html_url 2> "$errors") || warn post
  echo "::notice::posted the comment: $url"
fi
echo "comment-url=$url" >> "${GITHUB_OUTPUT:-/dev/null}"
