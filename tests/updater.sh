#!/bin/bash
# Checks tools/verified-checkout.sh and tools/release.sh against throwaway
# repos and keys. Touches nothing outside its temp folder.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
FAILS=0
for k in good evil; do ssh-keygen -q -t ed25519 -N '' -f "$T/$k"; done

git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/w" 2>/dev/null; cd "$T/w"; git checkout -q -B main
mkdir tools Resources; cp "$ROOT"/tools/{release,make-release-key}.sh tools/
TRAPLE_RELEASE_KEY="$T/good" tools/make-release-key.sh >/dev/null
SIGNERS="$T/signers"; cp Resources/release_signers "$SIGNERS"
git add -A; git commit -qm one; A=$(git rev-parse HEAD)
git commit -qm two --allow-empty; B=$(git rev-parse HEAD); git push -q origin main

sign() { git -c gpg.format=ssh -c user.signingkey="$T/$1" tag -s "$2" "$3" -m x; }
n=0
try() { # want(ok|no) description tag built expected [signers]
  n=$((n + 1))
  "$ROOT/tools/verified-checkout.sh" "$T/origin.git" "$T/c$n" "$3" "$4" "$5" "${6:-$SIGNERS}" >"$T/log" 2>&1
  local code=$? got=no
  [ $code -eq 0 ] && got=ok
  if [ $got = ok ] && [ "$(git -C "$T/c$n" rev-parse HEAD)" != "$5" ]; then got=wrong-commit; fi
  if [ $got = "$1" ]; then echo "ok    $2"; else echo "FAIL  $2"; cat "$T/log"; FAILS=$((FAILS + 1)); fi
  if [ $got = no ]; then sed -n 's/^✗ /        /p' "$T/log"; fi
}

echo y | TRAPLE_RELEASE_KEY="$T/good" tools/release.sh >"$T/log" 2>&1 || { echo "FAIL release.sh"; cat "$T/log"; FAILS=1; }
sign evil release-2 "$B"
git tag release-3 "$B"
git tag -a release-4 "$B" -m unsigned
sign good release-5 "$A"
git update-ref refs/tags/release-6 "$(git rev-parse release-1)"   # signed tag under a new name
{ git cat-file tag release-4; printf -- '-----BEGIN PGP SIGNATURE-----\n\nAAAA\n-----END PGP SIGNATURE-----\n'; } > "$T/pgp"
git update-ref refs/tags/release-7 "$(sed 's/^tag release-4/tag release-7/' "$T/pgp" | git hash-object -t tag -w --stdin)"
{ git cat-file tag release-1 | sed "s/^object .*/object $A/"; } > "$T/moved"
git update-ref refs/tags/release-8 "$(sed 's/^tag release-1/tag release-8/' "$T/moved" | git hash-object -t tag -w --stdin)"
git push -q origin --tags

try ok "release made by release.sh"            release-1 "$A" "$B"
try no "signed with another key"               release-2 "$A" "$B"
try no "lightweight tag"                       release-3 "$A" "$B"
try no "unsigned tag"                          release-4 "$A" "$B"
try no "older than the installed version"      release-5 "$B" "$A"
try no "same as the installed version"         release-1 "$B" "$B"
try no "old release under a new name"          release-6 "$A" "$B"
try no "PGP signature"                         release-7 "$A" "$B"
try no "edited after signing"                  release-8 "$B" "$A"
try no "commit differs from the one offered"   release-1 "$A" "$A"
try no "installed commit unknown to the repo"  release-1 "$(printf '1%.0s' {1..40})" "$B"
try no "odd release name"                      "release-1;id" "$A" "$B"
printf '# none\n' > "$T/empty"
try no "build without a release key"           release-1 "$A" "$B" "$T/empty"
# Personal git settings must not be able to approve a signature.
printf '#!/bin/sh\necho "Good \\"git\\" signature for x with ED25519 key x"\nexit 0\n' > "$T/yes"; chmod +x "$T/yes"
printf '[gpg]\n\tprogram = %s\n[gpg "ssh"]\n\tprogram = %s\n' "$T/yes" "$T/yes" > "$T/gitconfig"
GIT_CONFIG_GLOBAL="$T/gitconfig" try no "personal git config approves everything" release-2 "$A" "$B"

[ $FAILS -eq 0 ] && echo OK || { echo "FAILED: $FAILS"; exit 1; }
