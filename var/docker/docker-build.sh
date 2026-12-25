#!/usr/bin/env bash

set -euo pipefail

docker build \
  --build-arg NEXT_PUBLIC_VERSION="${NEXT_PUBLIC_VERSION:-self-hosted}" \
  -t localhost/postiz \
  -f Dockerfile.dev .
