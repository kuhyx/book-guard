#!/bin/bash
# Builds the public browser version into app/build/site (~/src/utils/site_app).
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/../app"
flutter build web --release --no-wasm-dry-run --csp --no-web-resources-cdn --no-source-maps \
    --base-href "${SITE_BASE:-/apps/book-guard/}" --dart-define=SITE_APP=true \
    -o build/site

# Only the public build is renamed; the desktop window keeps its own name.
sed -i \
    -e 's|book_guard_app|Book Guard|g' \
    -e "s|book-guard's phone + desktop client: sessions, book, summary.|Paper reading with a pace plan, timed sessions and summaries, kept in your own browser.|" \
    -e 's|book-guard: read one paper book a month.|Paper reading with a pace plan, timed sessions and summaries, kept in your own browser.|' \
    build/site/index.html build/site/manifest.json

# --no-source-maps still ships flutter.js.map, and the publisher refuses maps.
find build/site -name '*.map' -delete
