# Build static jq. The publish workflow only builds linux/amd64 (see
# .github/workflows/docker-publish.yaml), so no cross toolchain is needed here.
FROM --platform=$BUILDPLATFORM alpine:3.24 AS build-env

RUN apk add --update --no-cache \
    autoconf \
    automake \
    gcc \
    git \
    libc-dev \
    libtool \
    make

# Static jq
WORKDIR /
RUN git clone --recursive -b jq-1.8.2 --single-branch https://github.com/jqlang/jq.git
WORKDIR /jq
RUN autoreconf -fi;\
  ./configure --with-oniguruma=builtin;\
  make LDFLAGS=-all-static

# Build the existing helper CLIs against the dependencies locked in tools/go.mod.
FROM --platform=$BUILDPLATFORM golang:1.27.5-alpine AS go-tools
WORKDIR /src
COPY tools/go.mod tools/go.sum ./
RUN go mod download
ARG TARGETARCH
RUN CGO_ENABLED=0 GOOS=linux GOARCH=$TARGETARCH go build -mod=readonly -o /usr/local/bin/ tool

FROM boxboat/config-merge:0.2.3 AS config-merge

FROM alpine:3.24

# `apk upgrade` first so the packages shipped by the alpine:3.24 tag pick up
# every security fix published for the 3.24 branch since that tag was cut.
RUN apk upgrade --no-cache && apk add --no-cache \
  aria2 \
  busybox-static \
  curl \
  lz4 \
  nano \
  npm \
  procps \
  rsync \
  tar \
  unzip \
  wget \
  zstd

# Install busybox.
# Alpine's statically linked busybox package is used instead of an upstream
# release built from source: Alpine backports security fixes to it for the life
# of the release and `apk upgrade` above picks them up on every rebuild.
RUN mkdir -p /busybox && cp /bin/busybox.static /busybox/busybox

# Install jq
COPY --from=build-env /jq/jq /usr/local/bin/jq

# Keep the upstream scripts and install their patched dependencies from the lockfile.
COPY config-merge/package*.json /usr/local/config-merge/
RUN npm ci --prefix /usr/local/config-merge --omit=dev --ignore-scripts --no-audit --no-fund && npm cache clean --force
COPY --from=config-merge /usr/local/config-merge/*.js /usr/local/config-merge/*.sh /usr/local/config-merge/
COPY --from=config-merge /usr/local/bin/config-merge /usr/local/bin/config-merge
COPY --from=go-tools /usr/local/bin/envsubst /usr/local/bin/envsubst

# Add dasel (built from source in go-tools).
COPY --from=go-tools /usr/local/bin/dasel /usr/local/bin/dasel
