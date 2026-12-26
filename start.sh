#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$PROJECT_DIR/dist"
PORT="${PORT:-3000}"
DEPLOYMENT_FILE="/home/runner/work/_temp/omgithub-web/deployment-output.json"

run_timed() {
  /usr/bin/time -p "$@"
}

cd "$PROJECT_DIR"

if [[ -f package.json ]]; then
  if [[ -f package-lock.json ]]; then
    run_timed npm ci
  else
    run_timed npm install
  fi
  if node -e 'process.exit(require("./package.json").scripts?.build ? 0 : 1)'; then
    run_timed npm run build
  else
    run_timed mkdir -p "$BUILD_DIR"
    run_timed cp index.html app.js styles.css "$BUILD_DIR/"
  fi
else
  run_timed mkdir -p "$BUILD_DIR"
  run_timed cp index.html app.js styles.css "$BUILD_DIR/"
fi

run_timed python3 -c 'import json, os, sys; target, project, directory = sys.argv[1:]; os.makedirs(os.path.dirname(target), exist_ok=True); f = open(target, "w", encoding="utf-8"); json.dump({"project": project, "directory": directory}, f); f.write("\n"); f.close()' "$DEPLOYMENT_FILE" "$PROJECT_DIR" "$BUILD_DIR"

[[ -f "$BUILD_DIR/index.html" ]] || { echo "Build output is missing $BUILD_DIR/index.html" >&2; exit 1; }
echo "Serving $BUILD_DIR on 0.0.0.0:$PORT"
run_timed python3 -m http.server "$PORT" --bind 0.0.0.0 --directory "$BUILD_DIR"
