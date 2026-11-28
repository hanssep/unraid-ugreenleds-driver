#!/bin/bash
# Print the stable Unraid releases that have no kernel module here yet, as a JSON
# list of {version, url, sha256}. A kernel release on GitHub lists the Unraid
# versions it covers as "Unraid <version>" lines in its notes.
# Usage: discover-unraid.sh [only this version]
# Needs: curl, jq, gh, and GITHUB_REPOSITORY=<owner>/<repo>.
set -euo pipefail

# Older releases are not built.
MIN_UNRAID="${MIN_UNRAID:-7.4.1}"
ONLY="${1:-}"
REPO="${GITHUB_REPOSITORY:?set GITHUB_REPOSITORY}"

releases="$(curl -sSf https://releases.unraid.net/json |
  jq -c '.[] | select(.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$")) | {version, url: (.url | split("?")[0]), sha256}')"
built="$(gh api "repos/${REPO}/releases" --paginate --jq '.[].body' | tr -d '\r')"

while read -r release; do
  version="$(jq -r .version <<<"$release")"
  if [ -n "$ONLY" ]; then
    [ "$version" = "$ONLY" ] || continue
  else
    [ "$(printf '%s\n%s\n' "$MIN_UNRAID" "$version" | sort -V | head -1)" = "$MIN_UNRAID" ] || continue
    grep -qx "Unraid ${version}" <<<"$built" && continue
  fi
  echo "$release"
done <<<"$releases" | jq -cs .
