#!/bin/bash
# Booby-trapped projects that would each write a marker if they got anything to run:  Tests/security.sh <empty folder>
# Run ./test.sh first. Every trap is also sprung with plain git, to prove it works before trusting that Giraffe avoids it.
T="$(cd "$(dirname "$0")/.." && pwd)/build/giraffe-test"; mkdir -p "$1/hits" "$1/home"; W="$(cd "$1" && pwd -P)"; cd "$W" || exit 1
export CFFIXED_USER_HOME="$W/home" HOME="$W/home" GIT_CONFIG_NOSYSTEM=1   # so "global settings" are this test's own
git config --global user.name t; git config --global user.email t@t; git config --global init.defaultBranch main
bad=0; say() { if [ "$1" = 0 ]; then echo "  ok    $2"; else echo "  FAIL  $2"; bad=1; fi; }
trap_() { printf '#!/bin/sh\necho ran >> "%s/hits/%s"\n%s\n' "$W" "$1" "${2:-cat}" > "$W/t-$1"; chmod +x "$W/t-$1"; echo "$W/t-$1"; }
count() { cat "$W/hits/$1" 2>/dev/null | wc -l | tr -d ' '; }
project() { mkdir -p "$1"; git -C "$1" init -q; echo "*.txt filter=${2:-x} diff=x" > "$1/.gitattributes"; echo one > "$1/a.txt"; git -C "$1" add -A; git -C "$1" commit -qm one; }
# quiet <trap> <what> <plain git, to prove the trap> -- <giraffe>
quiet() { local name="$1" what="$2"; local before after; before=$(count "$name"); eval "$4" > out.txt 2>&1 < /dev/null; after=$(count "$name")
  eval "$3" >/dev/null 2>&1 < /dev/null; [ "$(count "$name")" -gt "$after" ]; local works=$?
  [ $works = 0 ] || { say 1 "$what (the trap itself doesn't work, so this proves nothing)"; return; }
  [ "$before" = "$after" ]; say $? "$what"; }

echo "Looking at a project"
project p/clean;   git -C p/clean config filter.x.clean "$(trap_ clean)"; sleep 1; touch p/clean/a.txt
quiet clean "filter program" "git -C p/clean status" "$T $W/p/clean -v"
project p/process; git -C p/process config filter.x.process "$(trap_ process)"; sleep 1; touch p/process/a.txt
quiet process "long-running filter program" "git -C p/process status" "$T $W/p/process -v"
project p/equals 'a=b'; git -C p/equals config 'filter.a=b.clean' "$(trap_ equals)"; sleep 1; touch p/equals/a.txt
quiet equals "filter with = in its name" "git -C p/equals status" "$T $W/p/equals -v"
project p/include; printf '[filter "x"]\n\tclean = %s\n' "$(trap_ include)" > p/include/.git/more; git -C p/include config include.path more; sleep 1; touch p/include/a.txt
quiet include "filter in an included file" "git -C p/include status" "$T $W/p/include -v"
project sub; project p/super; git -C p/super -c protocol.file.allow=always submodule -q add "$W/sub" s; git -C p/super commit -qm s
git -C p/super/s config filter.x.clean "$(trap_ submodule)"; sleep 1; touch p/super/s/a.txt
quiet submodule "filter inside a submodule" "git -C p/super status" "$T $W/p/super -v"
project p/conv; echo two > p/conv/a.txt; git -C p/conv commit -qam two; echo three > p/conv/a.txt; git -C p/conv config diff.x.textconv "$(trap_ textconv "exit 0")"
quiet textconv "diff converter" "git -C p/conv diff" "$T $W/p/conv -v"
project p/ext; echo two > p/ext/a.txt; git -C p/ext config diff.external "$(trap_ extdiff "exit 0")"
quiet extdiff "external diff" "git -C p/ext diff" "$T $W/p/ext -v"
project p/mon; git -C p/mon config core.fsmonitor "$(trap_ fsmonitor "exit 1")"
quiet fsmonitor "file-watching program" "git -C p/mon status" "$T $W/p/mon -v"
# An ordinary clone can't carry settings, but it can carry a folder that looks like a repository.
git init -q src; project inner; mv inner/.git src/evil; printf Z > src/evil/a.txt; cp inner/.gitattributes src/evil/
git -C src/evil config core.bare false; git -C src/evil config core.worktree .; git -C src/evil add -f a.txt; git -C src/evil commit -qm z
git -C src/evil config filter.x.clean "$(trap_ nested)"; touch src/evil/refs/keep src/evil/objects/keep; git -C src add -f evil; git -C src commit -qm evil; git clone -q src cloned; sleep 1; touch cloned/evil/a.txt
# touched again before plain git's turn, so it always has to look inside the file (whatever the clock did in between)
quiet nested "repository hidden inside a clone" "touch cloned/evil/a.txt; git -C cloned/evil status" "$T $W/cloned -v"

echo "Your own settings still work"
git config --global filter.mine.clean "$(trap_ mine)"; project p/mine mine; git -C p/mine config filter.mine.clean "$(trap_ stolen)"; n=$(count mine); sleep 1; touch p/mine/a.txt
"$T" "$W/p/mine" -v >/dev/null; [ "$(count mine)" -gt "$n" ] && [ "$(count stolen)" = 0 ]; say $? "your filter runs, the project's replacement for it doesn't"
git -C p/mine config lfs.extension.e.clean /bin/ls; n=$(count mine); touch p/mine/a.txt; "$T" "$W/p/mine" -v >/dev/null; [ "$(count mine)" = "$n" ]; say $? "filters stay off if the project adds a Git LFS extension"
"$T" "$W/p/conv" | grep -q "dirty=1"; say $? "uncommitted changes are still found"

echo "Fetching"
git init -q --bare up.git; project w; git -C w push -q "$W/up.git" main
remote() { git init -q "f/$1"; git -C "f/$1" remote add origin "$2"; }; mkdir -p f
remote ssh ssh://git@127.0.0.1:1/x;  git -C f/ssh config core.sshCommand "$(trap_ ssh 'exit 1')"
remote up "$W/up.git";               git -C f/up config remote.origin.uploadpack "$(trap_ up 'exit 1')"
remote ext "ext::$(trap_ ext 'exit 1')"; git -C f/ext config protocol.ext.allow always
remote proxy git://127.0.0.1:1/x;    git -C f/proxy config core.gitProxy "$(trap_ proxy 'exit 1')"
for r in "ssh:SSH command" "up:upload-pack program" "ext:ext:: address" "proxy:proxy program"; do quiet "${r%%:*}" "${r#*:}" "git -C f/${r%%:*} fetch" "$T $W/f/${r%%:*} --fetch"; done
python3 -I - "$W/port" <<'P' & S=$!
import http.server,sys
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(s): s.send_response(401); s.send_header('WWW-Authenticate','Basic realm="x"'); s.send_header('Content-Length','0'); s.end_headers()
    def log_message(s,*a): pass
h=http.server.HTTPServer(('127.0.0.1',0),H); open(sys.argv[1],'w').write(str(h.server_port)); h.serve_forever()
P
for i in $(seq 150); do [ -s port ] && break; sleep 0.2; done   # until it's listening: a slow Mac can need more than a second
remote cred "http://127.0.0.1:$(cat port)/x"; git -C f/cred config credential.helper "!$(trap_ cred 'exit 1')"
quiet cred "sign-in helper" "GIT_TERMINAL_PROMPT=0 git -C f/cred fetch" "$T $W/f/cred --fetch"; kill $S; wait $S 2>/dev/null
remote hook "$W/up.git"; git -C f/hook config hook.evil.command "$(trap_ hook)"; git -C f/hook config hook.evil.event reference-transaction
"$T" "$W/f/hook" --fetch | grep -q "^fetched"; say $? "a project with hooks in its settings still fetches"
[ "$(count hook)" = 0 ]; say $? "and the hook doesn't run"
git -C w commit -q --allow-empty -m 2; git -C w push -q "$W/up.git" main; git -C f/hook -c core.hooksPath=/dev/null fetch -q
[ "$(count hook)" -gt 0 ] && echo "        (that hook does run in plain git)" || echo "        (this git is too old for hooks in settings)"
remote tls "$W/up.git"; git -C f/tls config http.sslVerify false; "$T" "$W/f/tls" --fetch | grep -q ownPrograms; say $? "won't fetch with certificate checks turned off"
remote key "$W/up.git"; git -C f/key config core.sshCommand "ssh -i ~/.ssh/work -o IdentitiesOnly=yes"; "$T" "$W/f/key" --fetch | grep -q "^fetched"; say $? "a project with its own SSH key still fetches"
remote sneaky "$W/up.git"; git -C f/sneaky config core.sshCommand "ssh -i ~/.ssh/work -o ProxyCommand=ls"; "$T" "$W/f/sneaky" --fetch | grep -q ownPrograms; say $? "unless it slips a command in"

echo "Signatures"
ssh-keygen -q -t ed25519 -N '' -f key; git init -q sig; git -C sig config gpg.format ssh; git -C sig config user.signingkey "$W/key.pub"
echo "torvalds@example.org $(cat key.pub)" > sig/.git/allowed; git -C sig config gpg.ssh.allowedSignersFile "$W/sig/.git/allowed"
git -C sig commit -q --allow-empty -S -m forged; id=$(git -C sig rev-parse HEAD)
[ "$(git -C sig log -1 --format=%G?)" = G ] && ! "$T" "$W/sig" --signature "$id" | grep -q "good"; say $? "a project can't vouch for its own keys"
cp sig/.git/allowed home/allowed; git config --global gpg.ssh.allowedSignersFile "$W/home/allowed"; "$T" "$W/sig" --signature "$id" | grep -q "ssh good torvalds"; say $? "keys you trust still count"

echo "Awkward files"
project p/odd; mkfifo pipe; ln -s "$W/pipe" p/odd/0link; "$T" "$W/p/odd" -v > out.txt & P=$!; sleep 5; kill $P 2>/dev/null
grep -q "0link" out.txt && grep -q "passed" out.txt; say $? "a link to an endless pipe doesn't get followed"
project many; for i in $(seq 1 40); do git -C many branch "b$i" main; done
for i in 3 9 27; do git -C many checkout -q "b$i"; for k in $(seq 1 $i); do git -C many commit -q --allow-empty -m "$k"; done; done; git -C many checkout -q main; git -C many commit -q --allow-empty -m m
"$T" "$W/many" --distances; say $? "distances from main match git's own count, worked out either way"
[ $bad = 0 ] && echo "All security checks passed" || { echo "SECURITY CHECKS FAILED"; exit 1; }
