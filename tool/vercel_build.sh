#!/usr/bin/env bash
# Vercel build: installs Flutter, then builds the users' app (site root)
# and the management dashboard (/admin/) into build/web.
# SUPABASE_URL and SUPABASE_ANON_KEY come from the Vercel project's
# environment variables. Empty = demo data.
set -euo pipefail
FLUTTER_VERSION=3.47.9
if [ ! -x .flutter/bin/flutter ]; then
  curl -sSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" | tar -xJ
  mv flutter .flutter
fi
export PATH="$PWD/.flutter/bin:$PATH"
git config --global --add safe.directory '*'
flutter config --no-analytics >/dev/null
flutter pub get
DEFINES=(--dart-define=SUPABASE_URL="${SUPABASE_URL:-}" --dart-define=SUPABASE_ANON_KEY="${SUPABASE_ANON_KEY:-}")
flutter build web --release --pwa-strategy=none --base-href / "${DEFINES[@]}"
flutter build web --release --pwa-strategy=none -t lib/main_admin.dart -o build/web_admin --base-href /admin/ "${DEFINES[@]}"
SHA="${VERCEL_GIT_COMMIT_SHA:-local}"
for d in build/web build/web_admin; do
  cp tool/sw_cleanup.js "$d/flutter_service_worker.js"
  sed -i "s/__APP_VERSION__/${SHA:0:8}/" "$d/flutter_bootstrap.js"
done
rm -rf build/web/admin
cp -r build/web_admin build/web/admin
