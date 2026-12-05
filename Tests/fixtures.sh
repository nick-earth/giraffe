#!/bin/bash
# Makes a folder of awkward repositories: ./Tests/fixtures.sh <empty folder>
set -e
W="$1"; mkdir -p "$W"; cd "$W"
export GIT_AUTHOR_NAME=Ana GIT_AUTHOR_EMAIL=ana@example.com GIT_COMMITTER_NAME=Ana GIT_COMMITTER_EMAIL=ana@example.com
NOW=$(date +%s); T=$((NOW-86400*20))
c(){ T=$((T+${3:-5400})); echo "$1 $RANDOM" >> "${2:-notes.txt}"; git add -A; GIT_AUTHOR_DATE="$T +0000" GIT_COMMITTER_DATE="$T +0000" git commit -qm "$1" ${4:+-m "$4"}; }
m(){ T=$((T+3600)); GIT_AUTHOR_DATE="$T +0000" GIT_COMMITTER_DATE="$T +0000" git merge -q --no-ff -m "$1" "${@:2}"; }
CL="Co-Authored-By: Claude <noreply@anthropic.com>"
mkdir -p work/storefront && cd work/storefront && git init -qb main
echo .claude >> .gitignore
c "Initial storefront" app.js; c "Add product grid" grid.js; c "Set up continuous integration" ci.yml; git tag v1.0
git checkout -qb feature/search; c "Search index" search.js 5400 "$CL"; c "Rank results by stock" search.js
git checkout -q main; c "Fix price rounding" price.js; git checkout -qb fix/cart-total; c "Recalculate cart after coupon" cart.js
git checkout -q main; m "Merge fix/cart-total" fix/cart-total
git checkout -q feature/search; m "Merge main into feature/search" main; c "Highlight matches" search.js 5400 "$CL"
git checkout -q main; m "Merge feature/search" feature/search; git branch -qd feature/search
for b in one two three; do git checkout -qb oct-$b main; c "Port $b to TypeScript" $b.ts; done
git checkout -q main; m "Merge the TypeScript ports" oct-one oct-two oct-three; git branch -qD oct-one oct-two oct-three
git tag -a v1.1 -m "Release 1.1"; c "Bump dependencies" deps.txt
git clone -q --bare . "$W/.remote-storefront"; git remote add origin "$W/.remote-storefront"; git fetch -q; git branch -qu origin/main main; git remote set-head origin main
git worktree add -q -b claude/checkout-redesign .claude/worktrees/checkout-redesign; git worktree add -q -b claude/fix-flaky-tests .claude/worktrees/fix-flaky-tests; git worktree add -q -b claude/image-cdn .claude/worktrees/image-cdn
(cd .claude/worktrees/checkout-redesign; c "Split checkout into steps" checkout.js 5400 "$CL"; c "Keep the basket when paying fails" checkout.js 3600 "$CL"; git push -qu origin claude/checkout-redesign; c "Add address lookup" address.js 3600 "$CL"; echo wip >> checkout.js; echo new > receipt.js; mkdir steps; echo a > steps/a.js)
c "Update the footer links" footer.js
(cd .claude/worktrees/fix-flaky-tests; c "Wait for the clock in date tests" test.js 1800 "$CL"; echo x >> test.js)
git checkout -qb spike/edge-rendering HEAD~1; c "Try rendering at the edge" edge.js; c "Measure cold starts" edge.js
echo half >> edge.js; git stash -qm "cold start numbers"; echo u > u.txt; git stash -qum "untracked notes"
git checkout -q main; c "Cache product images" img.js; echo "tweak" >> img.js; git mv price.js pricing.js
echo "odd" > "naïve file (1).txt"
# remote has moved on
git clone -q "$W/.remote-storefront" "$W/.other"; (cd "$W/.other"; git checkout -q -b teammate/loyalty; c "Loyalty points" points.js; git push -q origin teammate/loyalty)
git fetch -q
cd "$W"; mkdir -p work/api && cd work/api && git init -qb master; c "API skeleton"; c "Health check"; git checkout -qb rate-limit; echo mine > notes.txt; c "Rate limiting"; git checkout -q master; echo theirs > notes.txt; c "Rewrite notes"; git checkout -q rate-limit; git rebase -q master >/dev/null 2>&1 || true
cd "$W"; mkdir bare-style && cd bare-style && git clone -q --bare "$W/.remote-storefront" .bare && echo "gitdir: ./.bare" > .git && git worktree add -q main main && git worktree add -q -b hotfix hotfix main && (cd hotfix; c "Hotfix" h.txt)
cd "$W"; mkdir -p empty && cd empty && git init -qb main
cd "$W"; mkdir -p empty-staged && cd empty-staged && git init -qb main && echo hi > a.txt && git add a.txt && echo there >> a.txt
cd "$W"; mkdir -p detached && cd detached && git init -qb main; c one; c two; c three; git checkout -q HEAD~1; c "Work on no branch"
cd "$W"; git init -qb main huge; python3 - "$NOW" <<'PY' | git -C huge fast-import --quiet
import sys,random
random.seed(4); now=int(sys.argv[1]); n=20000; w=sys.stdout.write
def commit(mark,ref,frm,merge,msg,t):
    w(f"commit {ref}\nmark :{mark}\ncommitter Dev {mark%9} <d{mark%9}@example.com> {t} +0000\ndata {len(msg)}\n{msg}\n")
    if frm: w(f"from :{frm}\n")
    if merge: w(f"merge :{merge}\n")
    w(f"M 100644 inline f{mark%50}.txt\ndata {len(msg)}\n{msg}\n")
main=1; commit(1,"refs/heads/main",0,0,"root",now-n*900); live=[]
for k in range(2,n+1):
    t=now-(n-k)*900; r=random.random()
    if r<.12 and len(live)<9: live.append([f"topic-{k}",k]); commit(k,f"refs/heads/topic-{k}",main,0,f"Start topic {k}",t)
    elif r<.22 and len(live)>3: b=live.pop(random.randrange(len(live))); commit(k,"refs/heads/main",main,b[1],f"Merge {b[0]}",t); main=k; w(f"reset refs/heads/{b[0]}\nfrom 0000000000000000000000000000000000000000\n\n")
    elif live and r<.8: b=random.choice(live); commit(k,f"refs/heads/{b[0]}",b[1],0,f"Change {k} on {b[0]}",t); b[1]=k
    else: commit(k,"refs/heads/main",main,0,f"Commit {k}",t); main=k
PY
git -C huge reset -q --hard main
for i in $(seq 1 45); do git init -qb main "$W/more/project-$i"; (cd "$W/more/project-$i"; T=$((NOW-86400*i*6)); c "First commit"; c "Second commit"; git checkout -qb idea; c "An idea"; git checkout -q main; c "Third commit"); done
