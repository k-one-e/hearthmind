#!/bin/bash
# Hearthmind installer.
#
#   curl -fsSL https://raw.githubusercontent.com/k-one-e/hearthmind/main/install.sh | bash
#
# Run from a checkout (./install.sh) to install that checkout instead of a download.
# Safe to re-run: it updates in place and keeps your chats, settings and models.
set -euo pipefail

REPO="k-one-e/hearthmind"

say() { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

src_dir=""
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
if [ -n "$here" ] && [ -f "$here/scripts/setup.sh" ]; then
  src_dir="$here"
else
  ref="${HEARTHMIND_REF:-}"
  if [ -z "$ref" ]; then
    ref="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null \
      | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1 || true)"
    ref="${ref:-main}"
  fi
  say "Downloading Hearthmind ($ref)"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/hearthmind.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL "https://github.com/$REPO/archive/$ref.tar.gz" | tar -xz -C "$tmp" --strip-components 1 \
    || die "could not download $REPO@$ref"
  src_dir="$tmp"
  export HEARTHMIND_REF="$ref"
fi

/bin/bash "$src_dir/scripts/setup.sh" "$src_dir" "$@"
