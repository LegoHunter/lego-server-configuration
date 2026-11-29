#!/usr/bin/env bash
# Prepares the release of an LCMS library (HOMELAB-180): cuts the release branch from develop and
# sets every -SNAPSHOT version in the POMs to its release version, in one commit.
#
# Run by hand from a clean clone of the library. Not a CI job on purpose: a branch pushed by a
# workflow's own token does not start other workflows, so the release check would not run.
#
#   release/<JIRA key>-<version>   the branch, cut from origin/develop
#   X.Y.Z-SNAPSHOT -> X.Y.Z        in every tracked pom.xml: the library's own version (all modules)
#                                  and any dependency or property that ends in -SNAPSHOT
#
# The dependencies' release versions must already be published; the pipeline's release check
# (the push of the branch) fails otherwise. Release libraries in dependency order: lego-data before
# lego-imaging.
#
# Usage: release-prepare.sh <JIRA key> [--push]
#   <JIRA key>   the release ticket (one per release or release train), for example HOMELAB-190
#   --push       also push the branch. Without it the branch stays local so the commit can be
#                reviewed first. The pull request into main is opened by hand either way.
#
# Next step after the release is approved and published: release-backmerge.sh.

set -euo pipefail

key="${1:-}"
push=false
[ "${2:-}" = --push ] && push=true
[[ "$key" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || { echo "Usage: $0 <JIRA key> [--push]   (for example HOMELAB-190)" >&2; exit 2; }

[ -f pom.xml ] || { echo "No pom.xml here: run this from the root of the library's clone." >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "The working tree has uncommitted changes. Commit or stash them first." >&2; exit 1; }

git fetch --quiet origin
git rev-parse -q --verify origin/develop >/dev/null || { echo "origin/develop not found." >&2; exit 1; }
git rev-parse -q --verify origin/main >/dev/null || { echo "origin/main not found: the library needs a main branch before its first release (see new-service-repo/README.md, Library releases)." >&2; exit 1; }

# The library's version on develop: the first <version> that is not inside <parent>.
snapshot=$(git show origin/develop:pom.xml | awk '
  /<parent>/ { in_parent = 1 } /<\/parent>/ { in_parent = 0; next }
  !in_parent && match($0, /<version>[^<]+<\/version>/) { print substr($0, RSTART + 9, RLENGTH - 19); exit }')
case "$snapshot" in
  *-SNAPSHOT) version=${snapshot%-SNAPSHOT} ;;
  *) echo "The version on develop is '$snapshot', not a -SNAPSHOT. Nothing to release." >&2; exit 1 ;;
esac

if git ls-remote --exit-code --tags origin "refs/tags/v$version" >/dev/null 2>&1; then
  echo "The tag v$version exists: version $version was released before. Move develop to a higher SNAPSHOT first." >&2
  exit 1
fi

branch="release/$key-$version"
git rev-parse -q --verify "refs/heads/$branch" >/dev/null && { echo "The branch $branch already exists locally." >&2; exit 1; }
git switch --quiet -c "$branch" origin/develop

# X.Y.Z-SNAPSHOT -> X.Y.Z inside any element whose name is, or ends in, "version".
git ls-files -z -- 'pom.xml' '*/pom.xml' \
  | xargs -0 sed -E -i 's#(<([A-Za-z0-9._-]*[vV]ersion)>[^<]*)-SNAPSHOT(</)#\1\3#g'

left=$(git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 grep -n -- '-SNAPSHOT' || true)
if [ -n "$left" ]; then
  echo "These -SNAPSHOT texts are not inside a version element; fix them by hand, then commit:" >&2
  echo "$left" >&2
  exit 1
fi

name=$(basename -s .git "$(git remote get-url origin)")
git --no-pager diff --stat
git commit --quiet -am "$key: Release $name $version

Sets every -SNAPSHOT version in the POMs to its release version, for the release
branch only. develop keeps its SNAPSHOT versions."
echo
echo "Created $branch with the release commit for $name $version."

if [ "$push" = true ]; then
  git push --quiet -u origin "$branch"
  echo "Pushed. The release check now runs on the branch."
else
  echo "Review the commit, then push it: git push -u origin $branch"
fi
echo "Then open the pull request into main, titled \"$key: Release $name $version\", and merge it"
echo "with a merge commit (not squash, not rebase)."
