#!/usr/bin/env bash
# Runs the load test on this computer. See load/README.md.
#
#     bash load/run.sh [customers] [agents] [messages each] [seconds]
set -o errexit -o nounset -o pipefail
cd "$(dirname "$0")/.."

export LOAD_CUSTOMERS="${1:-1000}" LOAD_AGENTS="${2:-50}"
export LOAD_MESSAGES="${3:-4}" LOAD_SECONDS="${4:-60}"
# Outside the project, which may be in a folder that is synced while we measure.
LOAD_FOLDER="$(mktemp -d)"
# Git Bash has its own way of writing Windows folders.
if command -v cygpath > /dev/null; then LOAD_FOLDER="$(cygpath -m "$LOAD_FOLDER")"; fi
export LOAD_FOLDER
echo "Files are in $LOAD_FOLDER"

# The live version and its settings, with a database of its own.
export MIX_ENV=prod PORT="${PORT:-8099}" PHX_HOST=localhost RELEASE_DISTRIBUTION=none
export DATABASE_URL="ecto://wicketdesk:wicketdesk_dev_only@127.0.0.1:5441/wicketdesk_load"
export DATABASE_SSL=false POOL_SIZE="${POOL_SIZE:-10}"
SECRET_KEY_BASE="$(node -e 'console.log(require("crypto").randomBytes(32).toString("base64"))')"
export SECRET_KEY_BASE
# Gives each customer and agent an address of their own.
export CLIENT_ADDRESS_HEADER=x-load-address

mix compile
mix ecto.create --quiet
mix ecto.migrate --quiet
MIX_ENV=test mix esbuild chat_test ../load/people.ts --platform=node "--outfile=$LOAD_FOLDER/people.mjs"

mix run --no-start load/server.exs > "$LOAD_FOLDER/server.log" 2>&1 &
server=$!
if node "$LOAD_FOLDER/people.mjs"; then
  wait "$server"
  node -e '
    const {samples, ...report} = JSON.parse(require("fs").readFileSync(process.argv[1]))
    console.log(JSON.stringify(report, null, 2))' "$LOAD_FOLDER/report.json"
else
  # Ends the server, which waits for this file.
  echo '{"sent": [], "screens": {}}' > "$LOAD_FOLDER/result.json"
  wait "$server" || true
  tail -20 "$LOAD_FOLDER/server.log"
  exit 1
fi
