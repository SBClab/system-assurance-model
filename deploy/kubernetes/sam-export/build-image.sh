#!/bin/sh
# Build and push the history pod image per architecture, then combine the tags.
#   build-image.sh amd64      build + push $IMAGE:$TAG-amd64
#   build-image.sh arm64      build + push $IMAGE:$TAG-arm64
#   build-image.sh manifest   combine both into $IMAGE:$TAG
# Needs `docker login code.sbclab.net`. Set TAG explicitly for deployed releases.
set -eu
IMAGE=${IMAGE:-code.sbclab.net/sbc/sam-export}
TAG=${TAG:-$(git -C "$(dirname "$0")/../../.." rev-parse --short HEAD)}
ROOT=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
DOCKERFILE=$ROOT/deploy/kubernetes/Dockerfile.sam-export

case "${1:-}" in
  amd64|arm64)
    docker build --platform "linux/$1" -f "$DOCKERFILE" -t "$IMAGE:$TAG-$1" "$ROOT"
    docker push "$IMAGE:$TAG-$1"
    ;;
  manifest)
    docker buildx imagetools create -t "$IMAGE:$TAG" "$IMAGE:$TAG-amd64" "$IMAGE:$TAG-arm64"
    docker buildx imagetools inspect "$IMAGE:$TAG"
    ;;
  *) echo "usage: $0 amd64|arm64|manifest" >&2; exit 2 ;;
esac
