#!/bin/bash
# Checks that fetching brings in a coworker's push and changes nothing of yours: ./Tests/fetch.sh <empty folder>
set -e
T="$(cd "$(dirname "$0")/.." && pwd)/build/giraffe-test"; W="$1"; mkdir -p "$W"; cd "$W"
export GIT_AUTHOR_NAME=T GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=T GIT_COMMITTER_EMAIL=t@example.com
ok(){ if eval "$2"; then echo "  ok    $1"; else echo "  FAIL  $1"; FAILED=1; fi; }
mine(){ git -C me for-each-ref refs/heads refs/stash; git -C me symbolic-ref HEAD; shasum me/.git/index me/.git/config; cat me/a.txt me/new.txt; git -C me diff; git -C me diff --cached; }
git init -q --bare -b main hub.git
git clone -q hub.git me 2>/dev/null; (cd me; git checkout -qb main; echo 1 > a.txt; git add .; git commit -qm one; git push -qu origin main; git branch doomed; git push -q origin doomed)
git clone -q hub.git coworker
(cd me; echo stashed >> a.txt; git stash -q; echo edit >> a.txt; echo s > staged.txt; git add staged.txt; echo n > new.txt
 git config fetch.prune true; mkdir -p .git/hooks; printf '#!/bin/sh\ntouch %s/hook-ran\n' "$W" > .git/hooks/reference-transaction; chmod +x .git/hooks/reference-transaction)
(cd coworker; echo 2 >> a.txt; git commit -qam "Coworker on main"; git checkout -qb feature; echo f > f.txt; git add .; git commit -qm "Coworker feature"; git push -q origin main feature; git push -q origin :doomed)
rm -f hook-ran; mine > before; "$T" me --fetch; mine > after
ok "coworker's commit on main arrived" '[ "$(git -C me log -1 --format=%s origin/main)" = "Coworker on main" ]'
ok "coworker's new branch arrived" 'git -C me rev-parse -q --verify origin/feature >/dev/null'
ok "branches, stash, index, config and files unchanged" 'cmp -s before after'
ok "nothing deleted, even with fetch.prune on" 'git -C me rev-parse -q --verify origin/doomed >/dev/null'
ok "repository hooks didn't run" '[ ! -e hook-ran ]'
(cd coworker; git checkout -q main; for i in $(seq 1 400); do seq $i $((i+300)) > big$i.txt; done; git add .; git commit -qm "Lots of files"; git push -q origin main)
ok "progress is reported and only goes up" 'R=$("$T" me --fetch -v); echo "        $R" | tail -1; echo "$R" | grep -q "reached 100 rising"'
git clone -q --mirror hub.git mirror.git; git -C mirror.git update-ref refs/heads/main "$(git -C me rev-parse main)"; B=$(git -C mirror.git rev-parse main)
ok "mirror is refused" '"$T" mirror.git --fetch | grep -q unsafeSetup && [ "$(git -C mirror.git rev-parse main)" = "$B" ]'
git -C me remote set-url origin https://no-such-host.invalid/x.git; ok "offline is reported" '"$T" me --fetch | grep -q unreachable'
git -C me remote set-url origin ssh://git@10.255.255.1/x.git; ok "silent server gives up quickly" 'R=$("$T" me --fetch); echo "        $R"; echo "$R" | grep -q unreachable'
[ -z "$FAILED" ] && echo "All fetch checks passed" || { echo "Fetch checks failed"; exit 1; }
