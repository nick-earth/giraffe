#!/bin/bash
# Makes the pretend projects the screenshots and the website's tour are taken of:
#   Tools/demo.sh <empty folder for the projects> <empty folder for a pretend home>
# Everything is make-believe and giraffe-themed: a small team at nick.earth building an app for logging giraffe
# sightings, plus a few personal projects.
# The home holds what shouldn't be among the projects: the remotes, teammates' clones, the signing key and a git
# config that trusts it (run the filming build with GIRAFFE_GIT_HOME=<home> so signed commits show as verified).
# Afterwards `<home>/push.sh` plays a teammate pushing two commits, for the app to fetch.
set -e
W="$1"; H="$2"; mkdir -p "$W" "$H/remotes" "$H/clones"; W="$(cd "$W" && pwd)"; H="$(cd "$H" && pwd)"
NOW=$(date +%s)

# the team
as(){ case $1 in
  maya) N="Maya Chen" E=maya@nick.earth;;     tom) N="Tom Okafor" E=tom@nick.earth;;
  priya) N="Priya Raman" E=priya@nick.earth;; lukas) N="Lukas Weber" E=lukas@nick.earth;;
  sofia) N="Sofia Alves" E=sofia@nick.earth;; me) N="Nick" E=nick@nick.earth;; esac
  export GIT_AUTHOR_NAME="$N" GIT_AUTHOR_EMAIL="$E" GIT_COMMITTER_NAME="$N" GIT_COMMITTER_EMAIL="$E"; }

# Maya signs with an SSH key that the pretend home trusts
ssh-keygen -q -t ed25519 -N '' -C maya@nick.earth -f "$H/maya-key"
echo "maya@nick.earth $(cut -d' ' -f1,2 "$H/maya-key.pub")" > "$H/allowed-signers"
printf '[gpg "ssh"]\n\tallowedSignersFile = %s\n[init]\n\tdefaultBranch = main\n' "$H/allowed-signers" > "$H/.gitconfig"
SIGN=(-c gpg.format=ssh -c user.signingkey="$H/maya-key")

# a line of code for a commit to add, in the file's language
code(){ case "$1" in
  *.ts|*.tsx|*.js) echo "export const $2 = true;";; *.go|*.swift|*.rs) echo "// $3";; *.py) echo "# $3";;
  *.css) echo "/* $3 */";; *.yml|*.yaml|*.tf|*.toml) echo "# $3";; *.json) echo "\"$3\",";; *) echo "$3";; esac; }
# c <who> <file> <message> [hours since the last commit]: a commit that adds a line to the file
c(){ as "$1"; T=$((T + ${4:-5} * 3600 + RANDOM % 1800)); mkdir -p "$(dirname "$2")"
  code "$2" "k$RANDOM" "$3" >> "$2"; git add -A
  GIT_AUTHOR_DATE="$T +0000" GIT_COMMITTER_DATE="$T +0000" git commit -q -m "$3"; }
# s: the same, signed by Maya
s(){ as maya; T=$((T + ${3:-4} * 3600)); mkdir -p "$(dirname "$1")"; code "$1" "k$RANDOM" "$2" >> "$1"; git add -A
  GIT_AUTHOR_DATE="$T +0000" GIT_COMMITTER_DATE="$T +0000" git "${SIGN[@]}" commit -q -S -m "$2"; }
# m <branch> <message>: Maya merges a pull request, signed
m(){ as maya; T=$((T + 2 * 3600 + RANDOM % 1800))
  GIT_AUTHOR_DATE="$T +0000" GIT_COMMITTER_DATE="$T +0000" git "${SIGN[@]}" merge -q --no-ff -S -m "$2" "$1"; }
put(){ mkdir -p "$(dirname "$1")"; cat > "$1"; }
remote(){ git init -q --bare -b main "$H/remotes/$1.git"; git remote add origin "$H/remotes/$1.git"; }

# ---- herd-web: logging giraffe sightings, where the tour happens ----------------------------------------------------
mkdir -p "$W/work/herd-web"; cd "$W/work/herd-web"; git init -qb main; remote herd-web
T=$((NOW - 86400 * 11))
printf 'node_modules\ndist\n.worktrees\n' > .gitignore
put package.json <<'END'
{
  "name": "herd-web",
  "private": true,
  "scripts": { "dev": "vite", "build": "tsc && vite build", "test": "vitest" }
}
END
put src/sightings/SpotMatchButton.tsx <<'END'
import { useSighting } from './useSighting';
import { formatHeight } from '../lib/units';

export function SpotMatchButton() {
  const { photo, height } = useSighting();

  return (
    <button className="match-button" onClick={() => findGiraffe(photo)}>
      Find this giraffe ({formatHeight(height)})
    </button>
  );
}

function findGiraffe(photo: string) {
  console.log('matching', photo);
}
END
s src/main.tsx "Import the sighting log from the old app" 0
c lukas .github/workflows/ci.yml "Run lint and unit tests in CI" 3
c sofia src/styles/tokens.css "Add coat-coloured design tokens"
c maya src/pages/Sightings.tsx "Add the sightings list"
git checkout -qb feature/sighting-photos
c priya src/photos/Gallery.tsx "Add a photo gallery to each sighting" 3
c priya src/photos/upload.ts "Upload photos straight from the field"
git checkout -q main
git checkout -qb fix/height-units
c tom src/lib/units.ts "Store heights in centimetres, not feet" 2
c tom src/lib/units.test.ts "Test height conversion for calves and adults" 3
git checkout -q main
c sofia src/pages/Giraffe.tsx "Show each giraffe's family tree" 2
m fix/height-units "Merge pull request #212 from fix/height-units"
git checkout -q feature/sighting-photos
c priya src/photos/Cover.tsx "Pick the sharpest photo as the cover" 3
git checkout -q main
m feature/sighting-photos "Merge pull request #208 from feature/sighting-photos"
c lukas package.json "Upgrade to Node 22" 4
s CHANGELOG.md "Release 2.4.0" 3; git tag -a v2.4.0 -m "Herd 2.4.0"
git checkout -qb perf/lazy-photos
c sofia src/photos/LazyPhoto.tsx "Lazy-load sighting photos" 2
c sofia vite.config.ts "Serve AVIF with a WebP fallback" 4
git checkout -q main
c tom src/lib/dates.ts "Format sighting dates with Intl.DateTimeFormat" 3
git branch -q fix/date-format HEAD
m perf/lazy-photos "Merge pull request #219 from perf/lazy-photos"
git branch -qD perf/lazy-photos feature/sighting-photos fix/height-units
c maya src/map/HerdMap.tsx "Show each herd on a map" 5
git checkout -qb spike/offline-maps
c lukas src/map/tiles.ts "Try caching map tiles for offline use" 3
c lukas src/map/tiles.ts "Measure the tile cache size" 4
echo "// tile cache: 38 MB for the reserve, 140 MB for the region" >> src/map/tiles.ts
GIT_AUTHOR_DATE="$T +0000" GIT_COMMITTER_DATE="$T +0000" git stash -q -m "tile cache numbers"
git checkout -q main
git checkout -qb feature/herd-groups
c priya src/herds/groups.ts "Group sightings into herds" 2
c priya src/herds/sync.ts "Sync herds across devices" 4
c priya src/herds/HerdDrawer.tsx "Add a herd drawer" 3
git checkout -q main
c lukas src/server/cache.ts "Cache sighting API responses for 60 seconds" 3
c sofia src/styles/cards.css "Tighten spacing on mobile sighting cards" 4
s src/search/index.ts "Search giraffes by name and herd" 3
c tom src/lib/units.ts "Show heights in the viewer's units" 5
git push -q origin main feature/herd-groups fix/date-format 2>/dev/null
git push -q origin --tags
git branch -q -u origin/main main; git branch -q -u origin/feature/herd-groups feature/herd-groups
git branch -q -u origin/fix/date-format fix/date-format
# Tom's branch is only on the remote so far
git clone -q "$H/remotes/herd-web.git" "$H/clones/tom"
(cd "$H/clones/tom"; git checkout -qb tom/spot-filters origin/main; c tom src/search/Filters.tsx "Filter giraffes by coat pattern and region" 2
  c tom src/search/Filters.tsx "Remember filters in the URL" 3; git push -q origin tom/spot-filters)
git fetch -q
# today: Maya on spot matching in a worktree, two commits pushed, one not, and more on the way
T=$((NOW - 3600 * 7))
git worktree add -q -b feature/spot-matcher .worktrees/spot-matcher main
cd .worktrees/spot-matcher
c maya src/sightings/Sighting.tsx "Add spot matching to sightings" 1
s src/sightings/reference.ts "Compare coat patterns with the reference herd" 1
git push -q -u origin feature/spot-matcher
c maya src/sightings/sideView.ts "Only match photos with a clear side view" 1
put src/sightings/SpotMatchButton.tsx <<'END'
import { useSighting } from './useSighting';
import { formatHeight } from '../lib/units';
import { hasSideView, matchSpots } from './matchSpots';

export function SpotMatchButton() {
  const { photo, height, herd } = useSighting();
  if (!hasSideView(photo)) return null;

  return (
    <button
      className="match-button"
      aria-label={`Find this ${formatHeight(height)} giraffe in ${herd.name}`}
      onClick={() => matchSpots({ photo, herd }).then(showMatches)}
    />
  );
}
END
put src/sightings/matchSpots.ts <<'END'
// Every giraffe's coat is unique, like a fingerprint: compare the patches on its side with the herd's.
export const hasSideView = (photo: Photo) => photo.pose === 'side' && photo.sharpness > 0.6;

export async function matchSpots({ photo, herd }: { photo: Photo; herd: Herd }) {
  const patches = await findPatches(photo, { minArea: 40, maxPatches: 120 });
  return herd.giraffes
    .map(giraffe => ({ giraffe, score: compareCoats(patches, giraffe.coat) }))
    .filter(match => match.score > 0.82)
    .sort((a, b) => b.score - a.score);
}
END
echo ".match-button { background: var(--coat-amber); height: 44px; }" >> src/styles/cards.css
cd "$W/work/herd-web"
# Priya's clone, ready to push more to her branch while the app is watching
git clone -q "$H/remotes/herd-web.git" "$H/clones/priya"
put "$H/push.sh" <<END
#!/bin/bash
# Priya pushes two commits to feature/herd-groups
set -e; cd "$H/clones/priya"; git checkout -q -B feature/herd-groups origin/feature/herd-groups
export GIT_AUTHOR_NAME="Priya Raman" GIT_AUTHOR_EMAIL=priya@nick.earth GIT_COMMITTER_NAME="Priya Raman" GIT_COMMITTER_EMAIL=priya@nick.earth
echo "export const mergeOverlapping = true;" >> src/herds/groups.ts; git commit -qam "Merge herds when two sightings overlap"
echo "export const sharedGiraffeTests = true;" >> src/herds/sync.ts; git commit -qam "Test merging herds that share a giraffe"
git push -q origin feature/herd-groups
END
chmod +x "$H/push.sh"

# ---- the rest of the folder: other work projects and some personal ones ---------------------------------------------
# p <group/name> <days since the last commit> <commits> [branch]: a new project, ready for commits
p(){ mkdir -p "$W/$1"; cd "$W/$1"; git init -qb "${4:-main}"; T=$((NOW - 86400 * $2 - $3 * 5 * 3600)); }
pushed(){ remote "$1"; git push -q -u origin "$(git branch --show-current)"; }

p work/herd-api 0 9
c tom cmd/api/main.go "Start the v2 API"; c tom internal/sightings/handler.go "Add the /v2/sightings endpoint"
c lukas internal/sightings/search.go "Paginate sighting search"; c tom internal/middleware/ratelimit.go "Return 429 when a client is rate limited"
c priya internal/herds/handler.go "Add herd endpoints"; pushed herd-api
git checkout -qb feature/webhooks; c tom internal/webhooks/dispatch.go "Send new-sighting webhooks with retries"; c tom internal/webhooks/sign.go "Sign webhook payloads"
git checkout -q main; c lukas internal/db/pool.go "Raise the connection pool to 40"; git push -q
echo "// TODO: per-ranger limits" >> internal/middleware/ratelimit.go; echo "package herds" > internal/herds/merge.go

p work/spot-it-ios 1 8
c sofia App/SpotItApp.swift "Set up the SwiftUI app"; c sofia App/GiraffeDetail.swift "Add the giraffe detail screen"
c maya App/Camera/SideViewGuide.swift "Guide the camera to a side view"; pushed spot-it-ios
git checkout -qb fix/offline-badge; c sofia App/Sync/OfflineBadge.swift "Show a badge for sightings waiting to sync"
git checkout -q main; c sofia App/Search/SearchView.swift "Suggest giraffe names as you type"; git push -q

p work/adoptions 3 8
c tom src/webhooks/stripe.go "Handle Stripe webhooks for adoptions"; c tom src/certificates/pdf.go "Send an adoption certificate"
c lukas src/store/idempotency.go "Store idempotency keys for 24 hours"; pushed adoptions
git checkout -qb feature/gift-adoptions; c tom src/gifts/gift.go "Adopt a giraffe as a gift"; git push -q -u origin feature/gift-adoptions
c tom src/gifts/schedule.go "Schedule gift emails for a birthday"; c tom src/gifts/card.go "Add a giraffe photo to the gift card"
git checkout -q main

p work/spots-design 5 7
c sofia tokens/color.css "Add coat colour tokens"; c sofia components/Button.tsx "Add button variants"
c sofia docs/colors.md "Document the coat colours"; c sofia tokens/dark.css "Add dark mode tokens"; git tag v1.8.0; pushed spots-design
git checkout -qb feature/spot-pattern; c priya components/SpotPattern.tsx "Draw a spot pattern for empty states"; git checkout -q main

p work/savanna-infra 9 6
c lukas clusters/staging.tf "Add the staging cluster"; c lukas secrets/README.md "Move secrets to SOPS"
c lukas db/postgres.tf "Upgrade Postgres to 16"; pushed savanna-infra
git checkout -qb chore/terraform-1-9; c lukas versions.tf "Upgrade to Terraform 1.9"; git checkout -q main

p work/ranger-docs 16 5
c maya guides/field-guide.md "Write the field guide for rangers"; c priya guides/photos.md "Explain how to take a side-view photo"
c maya README.md "Fix broken links"; pushed ranger-docs

p personal/giraffe-facts 0 5
c me src/facts.json "Add 40 giraffe facts"; c me src/cli.ts "Print a random fact"; c me src/cli.ts "Add --today for a fact a day"
T=$((NOW - 3600 * 9)); c me src/facts.json "A giraffe's tongue can be 50 cm long" 0
echo "// fact of the day: giraffes sleep about 30 minutes a day" >> src/cli.ts

p personal/coat-generator 2 6
c me src/voronoi.rs "Generate coat patches with Voronoi cells"; c me src/colour.rs "Pick patch colours from real coats"
c me src/export.rs "Export coats as SVG"; echo "// TODO: star-shaped Masai patches" >> src/voronoi.rs

p personal/neck-and-neck 1 6
c me src/game.ts "Start a giraffe racing game"; c me src/physics.ts "Necks sway when they run"
git checkout -qb draft/two-players; c me src/net.ts "Draft: two players over WebRTC"; git checkout -q main

p personal/acacia-blog 31 6
c me posts/longest-neck.md "Publish: why giraffes have long necks"; c me posts/spots.md "Publish: no two coats alike"
c me theme/style.css "Warmer colours"

p personal/feeder-cam 48 5
c me src/camera.py "Snap a photo at the feeder"; c me src/notify.py "Send a notification when a giraffe visits"
echo "Made the projects in $W (and the rest in $H)"
