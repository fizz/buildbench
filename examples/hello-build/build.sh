#!/usr/bin/env bash
# hello-build: a generic example that builds the official Redis Docker image from
# upstream source. Pick this if you want something real to benchmark but don't
# yet have your own build to point at.

set -ex

WORK=$(mktemp -d)
cd "$WORK"

curl -fsSL https://github.com/docker-library/redis/archive/refs/heads/master.tar.gz \
  | tar xz --strip-components=1

cd 7.4

docker build -t hello-build:redis .

docker images hello-build:redis
