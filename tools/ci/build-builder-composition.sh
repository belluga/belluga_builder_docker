#!/usr/bin/env bash
# Build the three Docker-owned images from gitlinks and emit their release manifest.
set -euo pipefail

if [[ $# != 3 || ! $1 =~ ^[^[:space:]@]+@sha256:[0-9a-f]{64}$ || ! $2 =~ ^[0-9a-f]{40}$ ]]; then
  echo 'Usage: build-builder-composition.sh READER_IMAGE_AT_DIGEST PACED_SHA MANIFEST_PATH' >&2
  exit 64
fi

reader_image=$1
reader_sha=$2
manifest=$(realpath -m -- "$3")
if [[ -d $manifest ]]; then
  echo 'MANIFEST_PATH must name a file.' >&2
  exit 64
fi
prefix=${BUILDER_IMAGE_PREFIX:-ghcr.io/belluga}
cd "$(git rev-parse --show-toplevel)"
docker_sha=$(git rev-parse HEAD)
git diff --quiet HEAD -- .gitmodules tools/ci/build-builder-composition.sh || {
  echo 'Commit the composition build configuration before publishing images.' >&2
  exit 1
}

pinned_checkout() {
  local path=$1 repository=$2 mode kind sha matched_path
  read -r mode kind sha matched_path < <(git ls-tree HEAD -- "$path") || true
  if [[ ${mode:-} != 160000 || $kind != commit || $matched_path != "$path" ]] ||
     [[ $(git config --blob HEAD:.gitmodules --get "submodule.$path.url") != "https://github.com/$repository.git" ]] ||
     [[ $(git -C "$path" rev-parse --show-toplevel 2>/dev/null) != "$PWD/$path" ]] ||
     [[ $(git -C "$path" rev-parse HEAD) != "$sha" ]] ||
     [[ -n $(git -C "$path" status --porcelain --untracked-files=normal) ]]; then
    printf 'Expected a clean %s checkout matching the gitlink in %s.\n' "$path" "$docker_sha" >&2
    return 1
  fi
  printf '%s\n' "$sha"
}

front_repo=belluga/builder_front
back_repo=belluga/builder_backend
reader_repo=belluga/delphi-ai
front_sha=$(pinned_checkout builder-front "$front_repo")
back_sha=$(pinned_checkout builder-back "$back_repo")

# Inspect the immutable external image without starting the Reader service.
docker run --rm --platform linux/amd64 --network none --entrypoint grep "$reader_image" \
  -aq "$reader_sha" /usr/local/bin/project-reader

metadata=$(mktemp)
pending_manifest=
cleanup() {
  rm -- "$metadata"
  if [[ -n $pending_manifest && -e $pending_manifest ]]; then
    rm -- "$pending_manifest"
  fi
}
trap cleanup EXIT

build_image() {
  local name=$1 path=$2 tree=$3 repository=$4 sha=$5 digest resolved
  shift 5
  local image="$prefix/builder-$name"
  local tag="$image:$docker_sha"
  : > "$metadata" || return
  git -C "$path" archive "$tree" |
    docker buildx build --platform linux/amd64 --push --metadata-file "$metadata" \
      --label "org.opencontainers.image.source=https://github.com/$repository" \
      --label "org.opencontainers.image.revision=$sha" --tag "$tag" "$@" - >&2 || return
  digest=$(jq -er '."containerimage.digest" | select(test("^sha256:[0-9a-f]{64}$"))' "$metadata") || return
  resolved=$(docker buildx imagetools inspect "$image@$digest" --format '{{.Manifest.Digest}}') || return
  if [[ $resolved != "$digest" ]]; then
    printf 'Published %s digest differs from Buildx metadata.\n' "$name" >&2
    return 1
  fi
  printf '%s@%s\n' "$image" "$digest"
}

viewer_image=$(build_image viewer builder-front "$front_sha" "$front_repo" "$front_sha" \
  --build-arg "BUILDER_SOURCE_SHA=$front_sha")
registry_image=$(build_image registry builder-back "$back_sha:go-app" "$back_repo" "$back_sha")
mcp_image=$(build_image mcp builder-back "$back_sha:mcp-app" "$back_repo" "$back_sha")

pending_manifest=$(mktemp -- "$manifest.XXXXXXXX")
jq -n \
  --arg docker_sha "$docker_sha" \
  --arg front_repo "$front_repo" --arg back_repo "$back_repo" --arg reader_repo "$reader_repo" \
  --arg front_sha "$front_sha" --arg back_sha "$back_sha" --arg reader_sha "$reader_sha" \
  --arg viewer "$viewer_image" --arg registry "$registry_image" --arg mcp "$mcp_image" --arg reader "$reader_image" '
  {
    schema_version: 1,
    docker: {repository: "belluga/belluga_builder_docker", commit: $docker_sha},
    gitlinks: {
      front: {repository: $front_repo, path: "builder-front", commit: $front_sha},
      back: {repository: $back_repo, path: "builder-back", commit: $back_sha}
    },
    images: {
      viewer: {repository: $front_repo, commit: $front_sha, image: $viewer},
      registry: {repository: $back_repo, commit: $back_sha, image: $registry},
      mcp: {repository: $back_repo, commit: $back_sha, image: $mcp},
      reader: {repository: $reader_repo, commit: $reader_sha, image: $reader}
    }
  }' > "$pending_manifest"
mv -fT -- "$pending_manifest" "$manifest"
