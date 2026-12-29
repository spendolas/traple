#!/bin/bash
# Publish the current main as an update: signs the next release-N tag and
# pushes it. Installed copies only update to tags signed this way, so merging
# to main ships nothing until you run this.
set -euo pipefail
cd "$(dirname "$0")/.."
KEY="${TRAPLE_RELEASE_KEY:-$HOME/.ssh/traple_release}"
SIGNERS="$PWD/Resources/release_signers"

die() { echo "✗ $1" >&2; exit 1; }
[ -f "$KEY" ] || die "No release key at $KEY. Run this on the Mac that has it, or see tools/make-release-key.sh."
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || die "Switch to main first."
[ -z "$(git status --porcelain --untracked-files=no)" ] || die "Commit or undo local changes first."
git fetch --quiet --tags origin main
[ "$(git rev-parse HEAD)" = "$(git rev-parse FETCH_HEAD)" ] || die "Local main differs from GitHub. Pull (or push) first."

LAST="$(git tag -l 'release-*' | sed -nE 's/^release-([0-9]+)$/\1/p' | sort -n | tail -1)"
TAG="release-$(( ${LAST:-0} + 1 ))"
if [ -n "$LAST" ]; then RANGE="release-$LAST..HEAD"; else RANGE="HEAD"; fi
[ -n "$(git log --format=%h -1 "$RANGE")" ] || die "Nothing new since release-$LAST."

echo "$TAG will contain these changes. Check that you know every one of them:"
echo
git --no-pager log -30 --format='  %h  %ad  %an  %s' --date=short "$RANGE"
echo
read -r -p "Sign and publish $TAG? [y/N] " ok
[ "$ok" = y ] || die "Cancelled."

git -c gpg.format=ssh -c gpg.ssh.program=/usr/bin/ssh-keygen -c user.signingkey="$KEY" \
  tag -s "$TAG" -m "Traple $TAG"
if ! git -c gpg.ssh.program=/usr/bin/ssh-keygen -c gpg.ssh.allowedSignersFile="$SIGNERS" \
     -c gpg.minTrustLevel=fully verify-tag "$TAG"; then
  git tag -d "$TAG" >/dev/null
  die "The key doesn't match Resources/release_signers, so apps would refuse this. Nothing published."
fi
git push --quiet origin "refs/tags/$TAG"
echo "✓ Published $TAG. Installed copies will offer it at their next check."
