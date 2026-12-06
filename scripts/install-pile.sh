#!/usr/bin/env bash
# Puts pile on the job's PATH: a release of multipile/pile-cli, checked
# against the release's SHA256SUMS, or, when PILE_BINARY is set, a pile the
# job already has.
#
# PILE_VERSION picks the release, 0.2 or later:
#   0.2             the newest v0.2.x that is not a prerelease
#   latest          the newest release
#   0.2.1, v0.2.1   exactly that release
#
# PILE_BINARY is the path of a pile, from the directory the step runs in,
# such as one an earlier step built. It takes precedence over PILE_VERSION,
# and nothing is downloaded or built.
#
# Needs GH_TOKEN for a release, and runs on a Linux or macOS runner. Sets
# the step output pile-version.
set -euo pipefail

repo=multipile/pile-cli
# The first pile the action works with: its pile diagram render draws Mermaid.
oldest=0.2.0
spec=${PILE_VERSION:-}
bin=${RUNNER_TEMP:-$(mktemp -d)}/pile-bin
mkdir -p "$bin"

finish() {
  echo "$bin" >> "${GITHUB_PATH:-/dev/null}"
  local version
  version=$("$bin/pile" version --format text | awk 'NR == 1 { print $2 }')
  echo "::notice::pile $version"
  echo "pile-version=$version" >> "${GITHUB_OUTPUT:-/dev/null}"
}

if [ -n "${PILE_BINARY:-}" ]; then
  if [ ! -f "$PILE_BINARY" ] || [ ! -x "$PILE_BINARY" ]; then
    echo "::error::pile-binary is $PILE_BINARY, which is not an executable file here"
    exit 1
  fi
  echo "::notice::using the pile at $PILE_BINARY"
  cp "$PILE_BINARY" "$bin/pile"
  finish
  exit 0
fi

case "$spec" in
  latest)
    tag=$(gh release view --repo "$repo" --json tagName --jq .tagName)
    ;;
  v[0-9]*.[0-9]*.[0-9]* | [0-9]*.[0-9]*.[0-9]*)
    tag=v${spec#v}
    ;;
  [0-9]*.[0-9]* | v[0-9]*.[0-9]*)
    minor=${spec#v}
    tag=$(gh api --paginate "repos/$repo/releases" \
      --jq '.[] | select(.draft == false and .prerelease == false) | .tag_name' |
      grep -E "^v${minor//./\\.}\.[0-9]+$" | sort -V | tail -n 1 || true)
    if [ -z "$tag" ]; then
      echo "::error::no release of pile matches $spec (v$minor.x)"
      exit 1
    fi
    ;;
  *)
    echo "::error::pile-version is $spec: give a major.minor (0.2), latest, or a version (0.2.1)"
    exit 1
    ;;
esac
if [ "$(printf '%s\n' "v$oldest" "$tag" | sort -V | head -n 1)" != "v$oldest" ]; then
  echo "::error::pile-version is $spec, which is $tag: the action needs pile $oldest or later"
  exit 1
fi

case "$(uname -s)" in
  Linux) os=linux ;;
  Darwin) os=darwin ;;
  *) echo "::error::no pile release for $(uname -s)"; exit 1 ;;
esac
case "$(uname -m)" in
  x86_64 | amd64) arch=amd64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *) echo "::error::no pile release for $(uname -m)"; exit 1 ;;
esac

dir=$(mktemp -d)
if ! gh release download "$tag" --repo "$repo" --dir "$dir" \
  --pattern "pile-*-$os-$arch.tar.gz" --pattern SHA256SUMS; then
  echo "::error::could not download pile $tag for $os-$arch"
  exit 1
fi
if command -v sha256sum > /dev/null; then
  (cd "$dir" && sha256sum --check --ignore-missing SHA256SUMS)
else
  (cd "$dir" && grep -- "-$os-$arch.tar.gz" SHA256SUMS | shasum -a 256 --check)
fi
tar -xzf "$dir"/pile-*-"$os-$arch".tar.gz -C "$bin" pile
finish
