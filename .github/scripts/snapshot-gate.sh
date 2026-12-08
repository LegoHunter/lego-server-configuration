#!/usr/bin/env bash
# The release gate: fails when the project being released uses any -SNAPSHOT version.
#
# Owner's rule: a PROD deployment, and a library release, is built only on release versions. develop
# and DEV stay free to use SNAPSHOTs, so this gate runs only on release branches and on main.
#
# Run from the root of a Maven project (a library or a service), in CI or by hand. Three checks:
#   1. The POMs: no tracked pom.xml may contain the text "-SNAPSHOT" at all. That covers the
#      project's own version, its parent, properties, plugins and dependencies. Strict on purpose:
#      a comment that mentions a SNAPSHOT version fails too.
#   2. The resolved dependencies: Maven builds the project (GATE_MAVEN_GOALS, default "verify", so
#      the tests run) and lists every dependency it resolved, direct and transitive. None may be a
#      SNAPSHOT. This catches a SNAPSHOT that a released dependency drags in.
#   3. With --jar <file> (services): no file in the Spring Boot jar's BOOT-INF/lib may be a
#      SNAPSHOT. This checks the thing that is deployed, with no Maven involved. The file may be a
#      pattern in quotes ('target/*.jar'); it is resolved after the build of check 2 and must match
#      exactly one file.
#
# Every offending POM line and artifact is named. Exit code 1 when the gate fails.
#
# Usage: snapshot-gate.sh [--jar 'target/*.jar'] [--skip-build]
#   --skip-build   run only check 1 (and 3): no Maven run. For a quick look by hand.
# Environment:
#   GATE_MAVEN_GOALS   Maven goals run before the dependency list (default: verify)

set -euo pipefail

jar=""
skip_build=false
while [ $# -gt 0 ]; do
  case "$1" in
    --jar) jar="${2:?--jar needs a file}"; shift 2 ;;
    --skip-build) skip_build=true; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

error() { echo "::error title=Release gate::$*"; }
failed=false

# ---- 1. The POMs ----------------------------------------------------------------------------
pom_hits=$(git ls-files -z -- 'pom.xml' '*/pom.xml' | xargs -0 -r grep -Hn -- '-SNAPSHOT' || true)
if [ -n "$pom_hits" ]; then
  failed=true
  error "A pom.xml still has a -SNAPSHOT version. A release is built only on release versions."
  echo "POM lines with -SNAPSHOT:"
  echo "$pom_hits" | sed 's/^/  /'
else
  echo "POMs: no -SNAPSHOT version."
fi

# ---- 2. The resolved dependencies -------------------------------------------------------------
if [ "$skip_build" != true ]; then
  # One list per module, under its target/ (a relative outputFile is resolved per module).
  find . -path '*/target/snapshot-gate-deps.txt' -delete 2>/dev/null || true
  # shellcheck disable=SC2086
  mvn --batch-mode ${GATE_MAVEN_GOALS:-verify} dependency:list \
    -DoutputFile=target/snapshot-gate-deps.txt -Dsort=true
  dep_hits=$(find . -path '*/target/snapshot-gate-deps.txt' -exec cat {} + \
    | grep -E -- '-SNAPSHOT(:|$| )' | sed -E 's/^ +//; s/ -- .*//' | sort -u || true)
  if [ -n "$dep_hits" ]; then
    failed=true
    error "Maven resolved a -SNAPSHOT dependency (direct or transitive). Release that library first, or move to a released version."
    echo "Resolved SNAPSHOT dependencies:"
    echo "$dep_hits" | sed 's/^/  /'
  else
    echo "Resolved dependencies: no SNAPSHOT."
  fi
fi

# ---- 3. The built jar (services) --------------------------------------------------------------
if [ -n "$jar" ]; then
  # shellcheck disable=SC2206
  jars=( $jar )   # unquoted on purpose: resolves a pattern such as target/*.jar
  if [ "${#jars[@]}" -ne 1 ] || [ ! -f "${jars[0]}" ]; then
    error "Expected exactly one jar for '$jar', found: ${jars[*]}"
    exit 1
  fi
  jar=${jars[0]}
  jar_hits=$(unzip -Z1 "$jar" | grep -E '^BOOT-INF/lib/.*-SNAPSHOT' || true)
  if [ -n "$jar_hits" ]; then
    failed=true
    error "The jar $jar contains a -SNAPSHOT library."
    echo "SNAPSHOT libraries in the jar:"
    echo "$jar_hits" | sed 's/^/  /'
  else
    echo "Jar $jar: no SNAPSHOT library."
  fi
fi

if [ "$failed" = true ]; then
  [ -n "${GITHUB_STEP_SUMMARY:-}" ] && echo "**Release gate FAILED:** a -SNAPSHOT version is in use. See the job log for each one." >> "$GITHUB_STEP_SUMMARY"
  exit 1
fi
echo "Release gate passed."
