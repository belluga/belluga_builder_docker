#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -P "$(dirname "$0")/../.." && pwd)
delphi_root="$repo_root/delphi-ai"

test ! -e "$repo_root/local-api/artifact-status"
test ! -e "$repo_root/local-api/knowledge-status"
test ! -e "$delphi_root/local-api/run"

bash "$delphi_root/local-api/tests/run_prepared_image_test.sh"
exec bash "$delphi_root/local-api/tests/run_cli_fixtures.sh" --artifact-preflight-only
