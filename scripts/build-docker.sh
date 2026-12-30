#!/bin/sh
# Build the drone-runner-docker Go binaries (in an ephemeral Alpine-based
# container) and the per-architecture runner images, then combine them
# into a multi-arch manifest when both architectures are built.
#
# Usage: build-docker.sh [-m ARCH] TAG [TAG...]
#
#   -m ARCH   Target architecture(s): amd64 (aliases: x86, x86_64) and/or
#             arm64 (alias: aarch64), combined with ',' or '+'
#             (e.g. -m amd64,arm64 or -m x86_64+aarch64).
#             Default: amd64+arm64 on an Arm Mac running OrbStack,
#             otherwise the host machine's native architecture.
#   TAG ...   One or more tags. Each architecture image is published as
#             <IMAGE>:<TAG>-<arch>; when both architectures are built a
#             combined manifest <IMAGE>:<TAG> is also published.
#
# IMAGE defaults to drone/drone-runner-docker and can be overridden via
# the IMAGE environment variable.
set -eu

IMAGE=${IMAGE:-drone/drone-runner-docker}
GO_IMAGE=golang:alpine

usage() {
	cat >&2 <<-EOF
	Usage: build-docker.sh [-m ARCH] TAG [TAG...]

	  -m ARCH   amd64 and/or arm64 (aliases: x86, x86_64, aarch64),
	            combined with ',' or '+' (e.g. -m amd64,arm64).
	            Default: amd64+arm64 on an Arm Mac with OrbStack,
	            otherwise the host's native architecture.
	  TAG ...   Image tag(s); images are pushed as
	            $IMAGE:<TAG>-<arch> plus a combined $IMAGE:<TAG>
	            manifest when both architectures are built.
	EOF
}

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

# Canonicalise one architecture name; print nothing and return 1 if unknown.
canonical_arch() {
	case "$1" in
	amd64 | x86 | x86_64) printf 'amd64\n' ;;
	arm64 | aarch64) printf 'arm64\n' ;;
	*) return 1 ;;
	esac
}

# Native architecture of this machine; print nothing and return 1 if unknown.
native_arch() {
	case "$(uname -m)" in
	x86_64 | amd64) printf 'amd64\n' ;;
	arm64 | aarch64) printf 'arm64\n' ;;
	*) return 1 ;;
	esac
}

# True if the current Docker context/info indicates OrbStack.
is_orbstack() {
	ctx=$(docker context show 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)
	case "$ctx" in
	*orbstack*) return 0 ;;
	esac
	os=$(docker info --format '{{.OperatingSystem}}' 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)
	case "$os" in
	*orbstack*) return 0 ;;
	esac
	return 1
}

# --- Parse arguments -------------------------------------------------------

ARCHES=''
while [ $# -gt 0 ]; do
	case "$1" in
	-m)
		[ $# -ge 2 ] || { usage; die 'Option -m requires an argument'; }
		# Split on ',' or '+' and canonicalise each token.
		# shellcheck disable=SC2046 # word splitting of the list is intended
		for token in $(printf '%s' "$2" | tr ',+' '  '); do
			arch=$(canonical_arch "$token") ||
				die "Unknown architecture: '$token' (expected amd64 and/or arm64)"
			case " $ARCHES " in
			*" $arch "*) ;; # already selected
			*) ARCHES="$ARCHES $arch" ;;
			esac
		done
		shift 2
		;;
	-h | --help)
		usage
		exit 0
		;;
	--)
		shift
		break
		;;
	-*)
		usage
		die "Unknown option: '$1'"
		;;
	*)
		break
		;;
	esac
done

[ $# -ge 1 ] || { usage; die 'at least one TAG is required'; }
for tag in "$@"; do
	case "$tag" in
	'' | -*)
		usage
		die "Invalid tag: '$tag'"
		;;
	esac
	# Docker tag grammar: [A-Za-z0-9_][A-Za-z0-9_.-]{0,127}
	length=$(printf '%s' "$tag" | wc -c | tr -d ' ')
	[ "$length" -le 128 ] || die "Tag '$tag' is too long"
	case "$tag" in
	*[!A-Za-z0-9_.-]*)
		die "Tag '$tag' contains invalid characters"
		;;
	esac
done

# --- Resolve architectures -------------------------------------------------

if [ -z "$ARCHES" ]; then
	if [ "$(uname -s)" = 'Darwin' ] && [ "$(uname -m)" = 'arm64' ] && is_orbstack; then
		ARCHES=' amd64 arm64'
	else
		arch=$(native_arch) ||
			die "Cannot determine native architecture from 'uname -m' ($(uname -m)); specify -m"
		ARCHES=" $arch"
	fi
fi
# Trim the leading space accumulated above.
ARCHES=${ARCHES# }

# --- Preflight -------------------------------------------------------------

command -v docker >/dev/null 2>&1 || die 'docker not found in PATH'
docker buildx version >/dev/null 2>&1 || die 'docker buildx not available'
for arch in $ARCHES; do
	[ -f "docker/Dockerfile.linux.$arch" ] ||
		die "Missing docker/Dockerfile.linux.$arch"
	mkdir -p "release/linux/$arch"
done

# --- Build Go binaries in an ephemeral container ---------------------------
# Running as the host uid/gid (with a writable HOME/cache under /tmp) means
# the files in release/ are owned by the host user, not root, so they can
# be rebuilt or deleted without permission errors.

printf '==> Building Go binaries for:%s in %s\n' "$(for a in $ARCHES; do printf ' linux/%s' "$a"; done)" "$GO_IMAGE"
# shellcheck disable=SC2086 # word splitting of $ARCHES is intended
docker run --rm \
	--volume "$PWD:/src" \
	--workdir /src \
	--user "$(id -u):$(id -g)" \
	--env HOME=/tmp \
	--env GOCACHE=/tmp/go-build-cache \
	--env GOPATH=/tmp/gopath \
	--env CGO_ENABLED=0 \
	--env GOOS=linux \
	"$GO_IMAGE" \
	sh -exc '
		for arch in "$@"; do
			GOARCH="$arch" go build -o "release/linux/$arch/drone-runner-docker" .
		done
	' sh $ARCHES

# --- Build and push per-architecture images --------------------------------

BUILT_TAGS=''
for arch in $ARCHES; do
	for tag in "$@"; do
		image_tag="$IMAGE:$tag-$arch"
		printf '==> Building %s (platform linux/%s)\n' "$image_tag" "$arch"
		docker buildx build \
			--platform "linux/$arch" \
			--tag "$image_tag" \
			--push \
			--file "docker/Dockerfile.linux.$arch" \
			.
		BUILT_TAGS="$BUILT_TAGS $image_tag"
	done
done

# --- Combine into a multi-arch manifest when both architectures built ------

case " $ARCHES " in
*" amd64 "*" arm64 "*)
	for tag in "$@"; do
		printf '==> Creating manifest %s from %s-%s and %s-%s\n' \
			"$IMAGE:$tag" "$IMAGE:$tag" amd64 "$IMAGE:$tag" arm64
		docker buildx imagetools create \
			--tag "$IMAGE:$tag" \
			"$IMAGE:$tag-amd64" \
			"$IMAGE:$tag-arm64"
		BUILT_TAGS="$BUILT_TAGS $IMAGE:$tag"
	done
	;;
esac

# --- Report ----------------------------------------------------------------

printf '\nBuilt and pushed:\n'
for image_tag in $BUILT_TAGS; do
	printf '  %s\n' "$image_tag"
done
