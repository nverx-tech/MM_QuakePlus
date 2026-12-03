#!/usr/bin/env bash
# Vercel has no Flutter preinstalled, so download it during the build.
set -e
if [ -d flutter ]; then
  (cd flutter && git pull)
else
  git clone https://github.com/flutter/flutter.git --depth 1 -b stable flutter
fi
flutter/bin/flutter config --enable-web --no-analytics
flutter/bin/flutter --version
flutter/bin/flutter pub get
