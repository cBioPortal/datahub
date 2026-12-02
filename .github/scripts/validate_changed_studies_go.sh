#!/usr/bin/env bash
# Validates the studies a pull request changes with cbioportal-go's study
# validator, which checks the same things as cbioportal-core's
# validateData.py (see https://github.com/cBioPortal/cbioportal-go/blob/main/docs/validator.md)
# and runs in seconds on large studies.
#
# Usage: validate_changed_studies_go.sh <base commit>
# Needs: docker, git lfs, and IMAGE (a cbioportal/cbioportal-go image).
# Writes text and HTML reports to REPORTS (default ./validation-reports) and
# a summary to GITHUB_STEP_SUMMARY when it is set. Exits 1 when a study has
# errors or could not be validated.
set -uo pipefail

base=$1
: "${IMAGE:?set IMAGE to a cbioportal/cbioportal-go image}"
reports=${REPORTS:-validation-reports}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
mkdir -p "$reports"

# A changed file's study directory: the folder under public/ or crdc/gdc/
# that holds it, one level up for its case lists and other subfolders.
studies=$(git diff --name-only --diff-filter=ACMRU "$base" HEAD -- public crdc/gdc \
  | grep -v '\.htm' \
  | awk -F/ '$1 == "public" && NF > 2 {print $1 "/" $2} $1 == "crdc" && NF > 3 {print $1 "/" $2 "/" $3}' \
  | sort -u)
if [ -z "$studies" ]; then
  echo "No studies changed."
  echo "No studies changed." >> "$summary"
  exit 0
fi

failed=0
# The validator's version and the validateData.py commit it matches.
version=$(docker run --rm --entrypoint cbioportal-import "$IMAGE" --version 2>&1 | paste -sd ";" - | sed "s/;/; /g")
echo "$version"
{
  echo "## Study validation (cbioportal-go)"
  echo
  echo "\`$version\` (image \`$IMAGE\`)"
  echo
  echo "| Study | Result |"
  echo "|---|---|"
} >> "$summary"
for study in $studies; do
  name=$(basename "$study")
  if [ ! -d "$study" ]; then
    echo "$study: removed by this pull request, not validated"
    echo "| \`$study\` | removed |" >> "$summary"
    continue
  fi
  echo "::group::$study"
  # .lfsconfig excludes every file from LFS downloads by default.
  git -c lfs.fetchexclude="" lfs pull -I "$study/**"
  docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/repo:ro" -v "$PWD/$reports:/reports" \
    --entrypoint cbioportal-import "$IMAGE" validate \
    -s "/repo/$study" -p /repo/.circleci/portalinfo --html-table "/reports/$name.html" \
    > "$reports/$name.txt" 2>&1
  status=$?
  cat "$reports/$name.txt"
  echo "::endgroup::"
  errors=$(grep -c '^ERROR: \|^CRITICAL: ' "$reports/$name.txt")
  warnings=$(grep -c '^WARNING: ' "$reports/$name.txt")
  case $status in
    0) result="✅ valid" ;;
    3) result="✅ valid, $warnings warnings" ;;
    1) result="❌ $errors errors, $warnings warnings"; failed=1 ;;
    *) result="❌ not validated (exit $status)"; failed=1 ;;
  esac
  echo "$study: $result"
  echo "| \`$study\` | $result |" >> "$summary"
done
{
  echo
  echo "The reports (text and HTML) are in this run's artifacts."
} >> "$summary"
exit $failed
