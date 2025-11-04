#!/usr/bin/env bash
set -euo pipefail

# Config
LOGIN="fs8080"
IMAGE=docker.io/$LOGIN/toolbox-vulk-radv
VERSION=${1:-$(date +%Y%m%d)}
PLATFORMS="linux/amd64"
REGISTRY="docker.io"

# Login (ensure Docker Hub PAT in $DOCKERHUB_TOKEN)
if ! podman login --get-login $REGISTRY 2>/dev/null | grep -q "^${LOGIN}\$"; then
  echo "🔐 Logging in to $REGISTRY as $LOGIN..."
  podman login "$REGISTRY" -u "$LOGIN"
fi

# Build multi-arch manifest
podman build --platform $PLATFORMS -t ${IMAGE}:${VERSION} -t ${IMAGE}:latest -f Dockerfile.vulkan-radv .

# Optional: test before pushing (example)
# podman run --rm ${IMAGE}:${VERSION} echo "✅ Build OK"

# Push both tags
podman push ${IMAGE}:${VERSION}
podman push ${IMAGE}:latest

echo "Pushed ${IMAGE}:${VERSION} and :latest to Docker Hub"
