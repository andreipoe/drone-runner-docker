1. Install go 1.27.5 or a later supported release
2. Test

    go test ./...

3. Build binaries

    sh scripts/build.sh

4. Build images

    docker build -t drone/drone-runner-docker:latest-linux-amd64 -f docker/Dockerfile.linux.amd64 .
    docker build -t drone/drone-runner-docker:latest-linux-arm64 -f docker/Dockerfile.linux.arm64 .
    (on an arm64 host, or with qemu/buildx emulation, for the arm64 image above)
