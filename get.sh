#!/bin/bash
# Install or update tvlink from GitHub in one line: main, or a commit, branch (eg feature/x) or tag of the repo.
#   curl -fsSL https://raw.githubusercontent.com/seslhq/tvlink/main/get.sh | sudo bash
#   curl -fsSL https://raw.githubusercontent.com/seslhq/tvlink/main/get.sh | sudo bash -s -- [--force] [COMMIT]
# Downloads the archive over https into a root-only temp dir, unpacks it whole, then runs its install.sh; the temp
# dir goes after. --force: run on something other than Raspberry Pi OS Lite trixie arm64 (or Debian with its repo).
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 cpwillis (https://github.com/seslhq/tvlink)
# All in main, run on the last line: a download cut short runs nothing.
main() {
  set -euo pipefail
  umask 022 # the same modes whatever umask sudo passed on (install.sh sets its own too)
  local force=0 ref=main archive=${TVLINK_ARCHIVE:-https://github.com/seslhq/tvlink/archive} dir id='' code='' arch
  die() { echo "$*" >&2; exit 1; }
  for a in "$@"; do
    case $a in
      --force) force=1 ;;
      -*) die "Usage: get.sh [--force] [COMMIT]" ;;
      *) ref=$a ;;
    esac
  done
  [ "$(id -u)" = 0 ] || die "Run as root: curl -fsSL .../get.sh | sudo bash"
  # Names as git allows them, a slash between parts (feature/x); no part starts with . or -, and no ..
  [[ $ref =~ ^[A-Za-z0-9][A-Za-z0-9._-]*(/[A-Za-z0-9][A-Za-z0-9._-]*)*$ && $ref != *..* ]] ||
    die "Not a commit, branch or tag: $ref"
  [[ $archive =~ ^https:// ]] || die "TVLINK_ARCHIVE must be an https link" # the test's stand-in, https too
  # shellcheck disable=SC1091
  [ ! -r /etc/os-release ] || { . /etc/os-release; id=${ID:-} code=${VERSION_CODENAME:-}; }
  arch=$(dpkg --print-architecture 2>/dev/null) || arch=$(uname -m)
  [[ $force = 1 || ($id =~ ^(debian|raspbian)$ && $code = trixie && $arch = arm64) ]] ||
    die "tvlink runs on Raspberry Pi OS Lite (trixie, 64-bit), not ${id:-unknown} ${code:-?} $arch." \
      "To try anyway: curl -fsSL .../get.sh | sudo bash -s -- --force"
  # Pi OS names itself debian: its Raspberry Pi repo (Chromium, lgpio, the kernel) tells it from plain Debian
  [[ $force = 1 ]] || grep -rqs archive.raspberrypi.com /etc/apt/sources.list /etc/apt/sources.list.d ||
    die "No Raspberry Pi repo (archive.raspberrypi.com): tvlink runs on Raspberry Pi OS Lite (trixie, 64-bit)." \
      "To try anyway: curl -fsSL .../get.sh | sudo bash -s -- --force"

  dir=$(mktemp -d /var/tmp/tvlink-get.XXXXXX) # root's, mode 700
  # shellcheck disable=SC2064 # expand now: dir is local
  trap "rm -rf '$dir'" EXIT
  echo "Downloading tvlink $ref"
  curl -fsSL -A 'tvlink (+https://github.com/seslhq/tvlink)' --proto =https --proto-redir =https -m 300 \
    -o "$dir/tvlink.tar.gz" "$archive/$ref.tar.gz" ||
    die "Download failed: $archive/$ref.tar.gz"
  mkdir "$dir/src"
  tar -xzf "$dir/tvlink.tar.gz" -C "$dir/src" --strip-components=1 --no-same-owner || die "Can't unpack the archive"
  [ -x "$dir/src/install.sh" ] || die "No install.sh in the archive"
  # The commit, from the pax header GitHub's archives carry: install.sh puts it in the version
  local commit
  commit=$(python3 -I -c 'import sys, tarfile; print(tarfile.open(sys.argv[1]).pax_headers.get("comment", ""))' \
    "$dir/tvlink.tar.gz" 2>/dev/null) || commit=''
  # Unpacked whole: now install. stdin is this script's pipe, so nothing below may read it.
  DEBIAN_FRONTEND=noninteractive TVLINK_COMMIT=$commit "$dir/src/install.sh" </dev/null
}
main "$@"
