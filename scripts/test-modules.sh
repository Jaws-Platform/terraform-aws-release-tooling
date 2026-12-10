#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
tofu fmt -check -recursive

for root in . modules/foundation modules/postgresql modules/ci-publisher examples/standalone modules/foundation/examples/standalone; do
  printf '\nOpenTofu configuration %s\n' "$root"
  tofu -chdir="$root" init -backend=false -lockfile=readonly -input=false "$@"
  tofu -chdir="$root" validate
done

tofu test
tofu -chdir=modules/foundation test
tofu -chdir=modules/postgresql test
tofu -chdir=modules/ci-publisher test
python3 -B -m unittest discover -s tests -p 'test_*.py'
