#!/usr/bin/env bash
# Builds the live version. The host runs this on every deploy.
set -o errexit -o nounset -o pipefail

export MIX_ENV=prod

mix local.hex --force --if-missing
mix local.rebar --force --if-missing
mix deps.get --only prod
mix compile --warnings-as-errors
mix tailwind.install --if-missing
mix esbuild.install --if-missing
mix assets.deploy
mix release --overwrite
