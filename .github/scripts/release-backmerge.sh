#!/usr/bin/env bash
# Finishes a release (HOMELAB-180) of an LCMS library or of an LCMS service: merges main back into
# develop.
#
# Run by hand from a clean clone, after the release was approved (library: published, the tag
# v<version> exists; service: deployed to PROD). It creates a branch from origin/develop with the
# merge of origin/main. Without that merge the next release branch conflicts with main in every
# pom.xml, because both sides changed the same version lines. The pull request goes into develop and
# must be merged with a merge commit.
#
# What develop holds afterwards (owner's decision, 2026-12-08): the RELEASE versions of the LCMS
# libraries that were just released, not a SNAPSHOT. A project names a library SNAPSHOT only while
# it needs code of that library that is not released yet. Where develop changed a version line after
# the release branch was cut (a newer SNAPSHOT), develop's line is kept.
#
# Library (no kubernetes/Containerfile): branch backmerge/<JIRA key>-<version>. A second commit
#   moves the library's own version to the next SNAPSHOT (all modules); the merge of the pull
#   request publishes it. Consumers move their develop to the RELEASE version X.Y.Z.
# Service (has kubernetes/Containerfile): branch backmerge/<JIRA key>, the merge only. The service's
#   own version loses its -SNAPSHOT too; nothing uses that version.
#
# Usage: release-backmerge.sh <JIRA key> [--next <X.Y.Z-SNAPSHOT>] [--push]
#   --next   library only: the new version of develop. Default: the patch number plus one
#            (1.1.0 -> 1.1.1-SNAPSHOT).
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

[ -f pom.xml ] || { echo "No pom.xml here: run this from the root of the library's or service's clone." >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "The working tree has uncommitted changes. Commit or stash them first." >&2; exit 1; }

git fetch --quiet --tags origin

name=$(basename -s .git "$(git remote get-url origin)")
kind=library
git cat-file -e origin/develop:kubernetes/Containerfile 2>/dev/null && kind=service

snapshots_left() {   # prints every -SNAPSHOT line of the POMs except the given version
  git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 grep -n -- '-SNAPSHOT' | grep -v -- ">${1:-no version given}<" || true
}
finish() {   # $1: pull request title
  if [ "$push" = true ]; then
    git push --quiet -u origin "$branch"
    echo "Pushed."
  else
    echo "Review the commits, then push: git push -u origin $branch"
  fi
  echo "Then open the pull request into develop, titled \"$1\", and merge it"
  echo "with a merge commit (a squash would drop the merge of main)."
}

if [ "$kind" = service ]; then
  [ -z "$next" ] || { echo "--next is for a library; a service has no version of its own to move." >&2; exit 2; }
  if git merge-base --is-ancestor origin/main origin/develop; then
    echo "develop already contains main: nothing to merge back." >&2; exit 1
  fi
  branch="backmerge/$key"
  git rev-parse -q --verify "refs/heads/$branch" >/dev/null && { echo "The branch $branch already exists locally." >&2; exit 1; }
  git switch --quiet -c "$branch" origin/develop

  # -X ours: where develop changed a line that the release commit also changed, develop wins.
  git merge --quiet --no-ff -X ours origin/main -m "$key: Merge main (release $name) back into develop"
  echo "Created $branch: main merged back into develop. Changes against develop:"
  git --no-pager diff --stat origin/develop HEAD
  others=$(snapshots_left)
  if [ -n "$others" ]; then
    echo
    echo "SNAPSHOT versions that stay in the POMs (develop moved them after the release branch was cut):"
    echo "$others" | sed 's/^/  /'
  fi
  finish "$key: Back-merge release $name"
  exit 0
fi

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

# -X ours: where develop changed a line that the release commit also changed, develop wins.
git merge --quiet --no-ff -X ours origin/main -m "$key: Merge main (release $name $released) back into develop"

# The library's own version moves on, in every module. Its LCMS dependencies keep the release
# versions that came in with the merge.
mvn --batch-mode -q versions:set -DnewVersion="$next" -DprocessAllModules=true -DgenerateBackupPoms=false

if [ "$(own_version < pom.xml)" != "$next" ] \
   || git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 grep -q -- ">$snapshot<"; then
  echo "The version is not $next in every pom.xml (root: $(own_version < pom.xml)). Lines with $snapshot:" >&2
  git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 grep -n -- ">$snapshot<" >&2 || true
  echo "Fix by hand, then commit." >&2
  exit 1
fi

git --no-pager diff --stat HEAD
git commit --quiet -am "$key: develop of $name moves to $next

After the release of $released: the library's own version moves from
$snapshot to $next in every module."
echo
echo "Created $branch: main merged back, $name now at $next."

stale=$(git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 grep -n -- ">$released<" || true)
if [ -n "$stale" ]; then
  echo
  echo "Lines that still say $released (fine for another dependency with that version; wrong for a module of $name):"
  echo "$stale" | sed 's/^/  /'
fi
others=$(snapshots_left "$next")
if [ -n "$others" ]; then
  echo
  echo "Other SNAPSHOT versions that stay in the POMs (develop moved them after the release branch was cut):"
  echo "$others" | sed 's/^/  /'
fi

finish "$key: Back-merge release $name $released; develop moves to $next"
echo "Consumers of $name: move their develop to the release version $released. A consumer names"
echo "$next only when it needs code of $name that is not released yet."
