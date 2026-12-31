#!/usr/bin/env bash
set -euo pipefail

cd "packages/$1"
# dartdoc no longer reports missing library comments.
for library in lib/*.dart; do
  docs=$(sed -n '/^library;/q;p' "$library")
  if ! grep -q '^library;' "$library" ||
    ! grep -q '^///' <<<"$docs" ||
    ! grep -q '^/// ```dart' <<<"$docs"; then
    echo "::error file=packages/$1/$library::needs a library doc comment with a Dart example before 'library;'"
    exit 1
  fi
done

# dartdoc can exit successfully with warnings.
log="$RUNNER_TEMP/$1-doc.log"
dart doc --validate-links --output "$RUNNER_TEMP/$1-api" 2>&1 | tee "$log"
grep -q '^Found 0 warnings and 0 errors\.$' "$log"
