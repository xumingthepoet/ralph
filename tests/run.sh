#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

bash "$ROOT_DIR/tests/test_parser.sh"
bash "$ROOT_DIR/tests/test_jobs.sh"
bash "$ROOT_DIR/tests/test_learning_guard.sh"
bash "$ROOT_DIR/tests/test_integration_mock.sh"

echo "All tests passed"
