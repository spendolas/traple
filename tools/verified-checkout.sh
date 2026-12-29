#!/bin/bash
# Fetch a release and check it out only if it is signed with the release key.
# Runs from inside the installed app (build.sh bundles it), never from the
# downloaded copy, so a tampered repo can't weaken the check.
#
# Usage: verified-checkout.sh <repo url> <empty dir> <tag> <built commit> <expected commit> <signers file>
set -euo pipefail
URL="$1"; DIR="$2"; TAG="$3"; BUILT="$4"; EXPECTED="$5"; SIGNERS="$6"

refuse() { echo "✗ Update refused: $1" >&2; exit 1; }

[[ "$TAG" =~ ^release-[0-9]+$ ]] || refuse "unexpected release name."
[[ "$BUILT" =~ ^[0-9a-f]{40}$ && "$EXPECTED" =~ ^[0-9a-f]{40}$ ]] || refuse "unexpected commit id."
grep -qE '^[^#[:space:]]' "$SIGNERS" 2>/dev/null || refuse "this build has no release key."

# Ignore personal git settings: they could swap the verification program.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
# Only SSH signatures from the bundled key count. PGP and X.509 always fail.
g() {
  git -C "$DIR" -c gpg.format=ssh -c gpg.ssh.program=/usr/bin/ssh-keygen \
    -c gpg.ssh.allowedSignersFile="$SIGNERS" -c gpg.minTrustLevel=fully \
    -c gpg.program=/usr/bin/false -c gpg.x509.program=/usr/bin/false "$@"
}

git clone --quiet --no-checkout --no-tags "$URL" "$DIR"
g fetch --quiet --no-tags origin "refs/tags/$TAG:refs/tags/$TAG"

g verify-tag "refs/tags/$TAG" || refuse "$TAG is not signed with the release key."
# The signature covers the name inside the tag: an old signed tag can't be
# republished under a new name.
[ "$(g cat-file tag "refs/tags/$TAG" | sed -n '/^$/q;s/^tag //p')" = "$TAG" ] || refuse "$TAG is a renamed older release."
COMMIT="$(g rev-parse "refs/tags/$TAG^{commit}")"
[ "$COMMIT" = "$EXPECTED" ] || refuse "$TAG changed since you checked for updates. Check again."
[ "$COMMIT" != "$BUILT" ] && g merge-base --is-ancestor "$BUILT" "$COMMIT" 2>/dev/null \
  || refuse "$TAG is not newer than the installed version."

# build.sh stamps the commit only on a clean "main", so use that name.
g checkout --quiet -B main "$COMMIT"
echo "✓ $TAG ($COMMIT) is signed with the release key."
