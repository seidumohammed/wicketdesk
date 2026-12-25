#!/usr/bin/env bash
# Updates the database, then starts the live version.
set -o errexit -o nounset -o pipefail

app="${MIX_BUILD_ROOT:-_build}/prod/rel/wicketdesk/bin/wicketdesk"

"$app" eval "Wicketdesk.Release.migrate()"
exec "$app" start
