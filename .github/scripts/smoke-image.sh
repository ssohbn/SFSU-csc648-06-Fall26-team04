#!/usr/bin/env bash
set -euo pipefail

container=$(docker run --detach --publish 127.0.0.1:6767:6767 "${1:?Image required}" -seed)
cleanup() {
  status=$?
  if (( status != 0 )); then
    docker logs "$container" >&2 || true
  fi
  docker rm --force "$container" >/dev/null
}
trap cleanup EXIT

test "$(curl -fsS --retry 30 --retry-all-errors --retry-delay 1 http://localhost:6767/up)" = ok
home=$(curl -fsS http://localhost:6767/)
[[ "$home" == *'Calc II Problem Nights'* ]]
docker inspect --format '{{.Image}}' "$container"
