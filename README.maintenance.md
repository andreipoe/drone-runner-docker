# Maintenance notes

Date: 2026-12-30

This branch (`maintenance`) records a security/maintenance pass over
`drone-runner-docker`, applied as one commit per step. **Only some
platforms have been updated:** the changes target Linux on x86‑64
(amd64) and aarch64 (arm64). The Windows (1809, ltsc2022) and
ppc64le pipelines have been removed from `.drone.yml` and their
entries from `docker/manifest.tmpl`, so CI on this branch builds
and publishes only the Linux images (their Dockerfiles remain in
the repo but are no longer built or published). The Linux and
manifest pipelines also trigger on `refs/heads/maintenance`, so
adding this branch to a Drone instance builds the updated images
from it directly.

## Changes

| Commit | Change |
|---|---|
| `7056aad` | CI builders `golang:1.21` → pinned `golang:1.27.5` (Go 1.21 is EOL since Aug 2024) |
| `d226a68` | Deps: docker v25.0.18 (same Engine API 1.44), runner‑go v1.13.0, x/net v0.64.0, x/text v0.45.0; go directive → 1.26.0; five test‑only vet fixes (`t.Error`/`t.Skip`) |
| `6e585b7` | `docker/distribution` → `distribution/reference` import swap (drops archived module) |
| `189a025` | Linux CI: `pull: always`, `plugins/docker:21.3.12` pinned |
| `051cbbf` | `Dockerfile.linux.{amd64,arm64}`: `alpine:3.23@sha256:469c9ea4…` (was floating `alpine:3`) |
| `92c3bd0` | tmate 2.4.0 tarballs verified with `sha256sum -c` before unpacking (version unchanged) |
| `15cfff0` | `WithAPIVersionNegotiation()` in `engine/engine.go`, so one binary works against older/newer daemons |
| `7ed11e1` | `govulncheck` CI gate (pinned v1.11.0, fails on reachable vulns only) + monthly `renovate.json` |
| `8749d5a` | Docs: fix references to nonexistent `scripts/build_all.sh`, `Dockerfile.linux.arm`, `version/version.go` |
| — | CI/manifest: remove windows‑1809, windows‑ltsc2022 and linux‑ppc64le pipelines and manifest entries; Linux + manifest pipelines trigger on `refs/heads/maintenance` |

Deliberately not done: Windows base‑image/manifest changes,
image scanning/signing/SBOM in CI (needs registry/signing
credentials), and version stamping at release time.

Verified on this branch: `go vet` clean, `go test ./...` passes,
`govulncheck` reports 0 reachable vulnerabilities, and
`sh scripts/build.sh` cross‑compiles amd64/arm64. The Docker images
themselves were not built in the maintenance environment (no Docker
available) — see below.

## Building the images

```bash
git checkout maintenance

# 1. Cross-compile the binaries (needs Go 1.27.5+; or use the golang:1.27.5 image)
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o release/linux/amd64/drone-runner-docker .
CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -o release/linux/arm64/drone-runner-docker .
# (sh scripts/build.sh builds every target instead)

# 2. Build the images (build context must be the repo root — the Dockerfiles ADD release/…)
docker buildx build --platform linux/amd64 --load -t drone/drone-runner-docker:maint-linux-amd64 -f docker/Dockerfile.linux.amd64 .
docker buildx build --platform linux/arm64 --load -t drone/drone-runner-docker:maint-linux-arm64 -f docker/Dockerfile.linux.arm64 .

# 3. Smoke test
docker run --rm drone/drone-runner-docker:maint-linux-amd64 --help
```

Notes: on an x86 host the arm64 build runs under qemu emulation via
buildx (ensure binfmt/qemu is registered, e.g.
`docker run --privileged --rm tonistiigi/binfmt --install all`) —
slow but works; building natively on an arm64 host is faster. A
checksum failure during the tmate step (`sha256sum -c -`) means the
download was corrupted or tampered with, and the build aborts.
