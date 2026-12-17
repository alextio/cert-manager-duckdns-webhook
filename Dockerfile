# The build stages run on the build machine's own architecture and
# cross-compile with GOOS/GOARCH, so a multi-arch build doesn't run the Go
# toolchain under emulation.
FROM --platform=$BUILDPLATFORM golang:1.27.5-alpine3.24 AS build_deps

RUN apk add --no-cache git

WORKDIR /workspace

COPY go.mod .
COPY go.sum .

# The cache mounts keep downloaded modules and compiled packages between
# builds, outside the image, so a rebuild only compiles what changed.
RUN --mount=type=cache,target=/go/pkg/mod go mod download

FROM build_deps AS build

COPY . .

ARG TARGETOS TARGETARCH
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -o webhook -ldflags '-w -extldflags "-static"' ./src

FROM alpine:3.24

# This stage runs in the target architecture (under emulation for a foreign
# one). Installing the package rather than copying the CA bundle keeps it in
# the image's package database, so the SBOM and scanners see it.
RUN apk add --no-cache ca-certificates

COPY --from=build /workspace/webhook /usr/local/bin/webhook

USER 65532:65532

ENTRYPOINT ["webhook"]
