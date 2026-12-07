#!/usr/bin/env bash
# Finishes the release of an LCMS library (HOMELAB-180): merges main back into develop and moves
# develop to the next SNAPSHOT version.
#
# Run by hand from a clean clone of the library, after the release was approved and published
# (the tag v<version> exists). It creates the branch backmerge/<JIRA key>-<version> from
# origin/develop with two commits:
#   1. the merge of origin/main. Without it the next release branch conflicts with main in every
#      pom.xml, because both sides changed the same version lines.
#   2. the POMs as they are on develop, with the library's own version moved from
#      X.Y.Z-SNAPSHOT to the next SNAPSHOT (all modules).
# develop therefore never holds a release version. The pull request goes into develop; its merge
# publishes the new SNAPSHOT.
#
# After this, every consumer still on X.Y.Z-SNAPSHOT builds against a SNAPSHOT nobody publishes any
# more. Move the consumers' develop to the new SNAPSHOT (the script lists the version to use).
#
# Usage: release-backmerge.sh <JIRA key> [--next <X.Y.Z-SNAPSHOT>] [--push]
#   --next   the new version of develop. Default: the patch number plus one (1.1.0 -> 1.1.1-SNAPSHOT).
#   --push   also push the branch. The pull request into develop is opened by hand either way.

set -euo pipefail

key="${1:-}"; shift || true
next=""; push=false
while [ $# -gt 0 ]; do
  case "$1" in
    --next) next="${2:?--next needs a version}"; shift 2 ;;
    --push) push=true; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ "$key" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || { echo "Usage: $0 <JIRA key> [--next <X.Y.Z-SNAPSHOT>] [--push]" >&2; exit 2; }

[ -f pom.xml ] || { echo "No pom.xml here: run this from the root of the library's clone." >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "The working tree has uncommitted changes. Commit or stash them first." >&2; exit 1; }

git fetch --quiet --tags origin

own_version() {   # the first <version> of a pom.xml that is not inside <parent>
  awk '/<parent>/ { in_parent = 1 } /<\/parent>/ { in_parent = 0; next }
       !in_parent && match($0, /<version>[^<]+<\/version>/) { print substr($0, RSTART + 9, RLENGTH - 19); exit }'
}
released=$(git show origin/main:pom.xml | own_version)
snapshot=$(git show origin/develop:pom.xml | own_version)

case "$released" in *-SNAPSHOT) echo "main has version $released: nothing was released from main." >&2; exit 1 ;; esac
git rev-parse -q --verify "refs/tags/v$released" >/dev/null \
  || { echo "The tag v$released does not exist: release $released is not published yet. Run this after the release." >&2; exit 1; }
[ "$snapshot" = "$released-SNAPSHOT" ] \
  || { echo "develop has version $snapshot, expected $released-SNAPSHOT. Was the back-merge done already?" >&2; exit 1; }

if [ -z "$next" ]; then
  [[ "$released" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || { echo "Cannot derive the next version from '$released'; pass --next." >&2; exit 1; }
  next="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] + 1))-SNAPSHOT"
fi
case "$next" in *-SNAPSHOT) ;; *) echo "--next must end in -SNAPSHOT (got '$next')." >&2; exit 1 ;; esac

branch="backmerge/$key-$released"
git rev-parse -q --verify "refs/heads/$branch" >/dev/null && { echo "The branch $branch already exists locally." >&2; exit 1; }
git switch --quiet -c "$branch" origin/develop

name=$(basename -s .git "$(git remote get-url origin)")
git merge --quiet --no-ff origin/main -m "$key: Merge main (release $name $released) back into develop"

# The POMs exactly as develop has them (SNAPSHOT versions), then the library's own version moved on.
mapfile -t poms < <(git ls-files -- 'pom.xml' '*/pom.xml')
git checkout --quiet origin/develop -- "${poms[@]}"
mvn --batch-mode -q versions:set -DnewVersion="$next" -DprocessAllModules=true -DgenerateBackupPoms=false

if git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 grep -q -- ">$snapshot<"; then
  echo "Some pom.xml still has the old version $snapshot:" >&2
  git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 grep -n -- ">$snapshot<" >&2
  echo "Fix by hand, then commit." >&2
  exit 1
fi

git --no-pager diff --stat HEAD
git commit --quiet -am "$key: develop of $name moves to $next

After the release of $released. The POMs are back on SNAPSHOT versions, with the
library's own version moved from $snapshot to $next."
echo
echo "Created $branch: main merged back, $name now at $next."

others=$(git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 grep -n -- '-SNAPSHOT' | grep -v -- ">$next<" || true)
if [ -n "$others" ]; then
  echo
  echo "Other SNAPSHOT versions in the POMs (check each is the dependency's current develop version):"
  echo "$others" | sed 's/^/  /'
fi

if [ "$push" = true ]; then
  git push --quiet -u origin "$branch"
  echo "Pushed."
else
  echo "Review the two commits, then push: git push -u origin $branch"
fi
echo "Then open the pull request into develop, titled \"$key: Back-merge release $name $released; develop moves to $next\"."
echo "Consumers of $name: move their develop from $snapshot to $next."
