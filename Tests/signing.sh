#!/bin/bash
# Checks that signed commits are read and verified correctly: ./Tests/signing.sh <empty folder>
set -e
T="$(cd "$(dirname "$0")/.." && pwd)/build/giraffe-test"; W="$1"; mkdir -p "$W/home"; cd "$W"
export HOME="$W/home" CFFIXED_USER_HOME="$W/home"   # trusted keys belong in the owner's settings, so use a pretend owner
export GIT_AUTHOR_NAME=T GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=T GIT_COMMITTER_EMAIL=t@example.com
is(){ R="$("$T" repo --signature "$2")"; if [ "$R" = "$3" ]; then echo "  ok    $1"; else echo "  FAIL  $1: got '$R', wanted '$3'"; FAILED=1; fi; }
ssh-keygen -q -t ed25519 -N '' -f known; ssh-keygen -q -t ed25519 -N '' -f stranger
echo "t@example.com $(cut -d' ' -f1,2 known.pub)" > allowed
git init -qb main repo; cd repo; git config gpg.format ssh; git config commit.gpgsign false; git config user.signingkey "$W/known"
echo 1 > a; git add .; git commit -qm plain; PLAIN=$(git rev-parse HEAD)
git commit -q --allow-empty -S -m signed; SIGNED=$(git rev-parse HEAD)
git -c user.signingkey="$W/stranger" commit -q --allow-empty -S -m stranger; OTHER=$(git rev-parse HEAD)
BAD=$(git cat-file commit "$SIGNED" | sed 's/^signed$/changed/' | git hash-object -t commit -w --stdin)
FAKE=$(git commit-tree -m "$(printf 'talks about it\n\ngpgsig -----BEGIN SSH SIGNATURE-----')" 'HEAD^{tree}')
GPG=$(git cat-file commit "$SIGNED" | sed 's/SSH SIGNATURE/PGP SIGNATURE/' | git hash-object -t commit -w --stdin)
cd ..
is "signed, but nothing here to check it against" "$SIGNED" "ssh unchecked - - t@example.com"
git config --global gpg.ssh.allowedSignersFile "$W/allowed"
is "unsigned" "$PLAIN" "none unchecked - - -"
is "signed by a known key" "$SIGNED" "ssh good t@example.com key t@example.com"
is "signed by an unknown key" "$OTHER" "ssh untrusted - key t@example.com"
is "changed after signing" "$BAD" "ssh bad - - t@example.com"
is "a message that only mentions a signature" "$FAKE" "none unchecked - - -"
printf '#!/bin/sh\ntouch %s/program-ran\nexit 1\n' "$W" > evil; chmod +x evil
for k in gpg.program gpg.openpgp.program gpg.ssh.program gpg.x509.program; do git -C repo config $k "$W/evil"; done
is "still verified when the repository names its own checker" "$SIGNED" "ssh good t@example.com key t@example.com"
"$T" repo --signature "$GPG" >/dev/null
[ ! -e program-ran ] && echo "  ok    the repository's checker never ran" || { echo "  FAIL  the repository's checker ran"; FAILED=1; }
[ -z "$FAILED" ] && echo "All signing checks passed" || { echo "Signing checks failed"; exit 1; }
