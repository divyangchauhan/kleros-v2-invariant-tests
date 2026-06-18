#!/usr/bin/env bash
# Run Echidna staking campaign via Docker
# Usage:
#   ./scripts/run-echidna.sh                       # Default: 50k sequences
#   ./scripts/run-echidna.sh --testLimit 500000    # Override: 500k sequences
#
# Prerequisites: Docker installed, Echidna image pulled:
#   docker pull ghcr.io/crytic/echidna/echidna:latest

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== Echidna Staking Campaign ==="
echo "Repo dir: $REPO_DIR"
echo "Config: echidna.yaml"
echo ""

echo "[1/2] Building verification targets..."
cd "$REPO_DIR"
forge build --force

echo "[2/2] Running Echidna via Docker..."

docker run --rm \
  -v "$REPO_DIR:/repo" \
  -w /repo \
  ghcr.io/crytic/echidna/echidna \
  echidna test/echidna/EchidnaStaking.sol \
    --contract EchidnaStaking \
    --config echidna.yaml \
    "$@"

echo ""
echo "=== Campaign complete ==="
echo "Corpus saved to: $REPO_DIR/echidna-corpus/"
