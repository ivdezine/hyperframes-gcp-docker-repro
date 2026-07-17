#!/usr/bin/env bash
# Minimal repro: fresh clone of hyperframes at v0.7.60, run the GCP adapter's
# documented image build. No modifications to the clone.
set -euo pipefail

git clone --depth 1 --branch v0.7.60 https://github.com/heygen-com/hyperframes.git
cd hyperframes
docker build -f packages/gcp-cloud-run/Dockerfile -t hyperframes-gcp:repro .
