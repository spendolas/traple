#!/bin/bash
# Creates the key that signs Traple releases. Run once, on one Mac.
#
# The private key stays in ~/.ssh on this Mac: not in the repo, not in Dropbox,
# not on GitHub. The public half goes into Resources/release_signers, gets built
# into the app, and every update is checked against it.
# Choose a passphrase when asked, and keep a backup of the key: without it the
# installed apps accept no more updates until you build once by hand.
set -euo pipefail
cd "$(dirname "$0")/.."
KEY="${TRAPLE_RELEASE_KEY:-$HOME/.ssh/traple_release}"

if [ ! -f "$KEY" ]; then
  mkdir -p "$(dirname "$KEY")"; chmod 700 "$(dirname "$KEY")"
  ssh-keygen -t ed25519 -C traple-release -f "$KEY"
  # An empty passphrase opens the key: throw it away instead of trusting it.
  if ssh-keygen -y -P '' -f "$KEY" >/dev/null 2>&1; then
    rm -f "$KEY" "$KEY.pub"
    echo "✗ The passphrase was empty, so no key was kept. Run this again." >&2
    exit 1
  fi
  echo "Copy the passphrase from where you saved it and enter it once more, to check it."
  until ssh-keygen -y -f "$KEY" >/dev/null; do
    echo "That did not open the key. Try again, or press Ctrl-C and delete $KEY to start over." >&2
  done
fi
{
  echo "# Public key that signs Traple releases (tools/make-release-key.sh)."
  echo "traple-release namespaces=\"git\" $(cut -d' ' -f1,2 "$KEY.pub")"
} > Resources/release_signers
echo "✓ Wrote Resources/release_signers. Commit it."
