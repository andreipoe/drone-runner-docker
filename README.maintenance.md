# Maintenance notes

**Updated**: 2026-12-30

This branch (`maintenance`) records a security/maintenance pass over
`drone-runner-docker`.
**Only some
platforms have been updated:** the changes target Linux on x86‑64
(amd64) and aarch64 (arm64).
The Windows (1809, ltsc2022) and
ppc64le pipelines have been removed from `.drone.yml` and their
entries from `docker/manifest.tmpl`

## Building the images

Use the helper build script:

```sh
./scripts/build-docker.sh
```

Or build manually:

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
