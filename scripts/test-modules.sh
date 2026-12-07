#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
tofu fmt -check -recursive

for root in . modules/foundation modules/postgresql examples/standalone modules/foundation/examples/standalone; do
  printf '\nOpenTofu configuration %s\n' "$root"
  tofu -chdir="$root" init -backend=false -lockfile=readonly -input=false "$@"
  tofu -chdir="$root" validate
done

tofu test
tofu -chdir=modules/foundation test
tofu -chdir=modules/postgresql test
python3 -B -m unittest discover -s tests -p 'test_render_check.py'
