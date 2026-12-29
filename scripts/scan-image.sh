#!/usr/bin/env bash
# Fails on HIGH/CRITICAL vulnerabilities that already have a fix.
set -euo pipefail
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
  aquasec/trivy@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36 \
  image --quiet --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$1"
