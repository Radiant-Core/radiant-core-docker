# syntax=docker/dockerfile:1
#
# Radiant Core (radiantd and radiant-cli) built from a signed release tag, for linux/amd64 and
# linux/arm64. Radiant publishes no Linux arm64 binaries, so both are built from source. The
# tag must carry a valid signature by RADIANT_SIGNER_FPR; the build stops otherwise.
#
#   docker buildx build --platform linux/amd64 --build-arg RADIANT_VERSION=3.1.2 .

ARG UBUNTU_IMAGE=ubuntu:24.04

FROM ${UBUNTU_IMAGE} AS build
ARG RADIANT_VERSION
ARG RADIANT_REPO=https://github.com/Radiant-Core/Radiant-Core.git
ARG RADIANT_SIGNER_FPR=C605C872AF056272CE650E699D2480A97B05F3B4
ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
        build-essential cmake ninja-build pkg-config python3 git gnupg ca-certificates \
        libboost-chrono-dev libboost-filesystem-dev libboost-thread-dev libboost-test-dev \
        libevent-dev libssl-dev libdb++-dev libminiupnpc-dev libzmq3-dev \
 && rm -rf /var/lib/apt/lists/*

COPY keys/ /keys/
RUN set -eu; \
    test -n "${RADIANT_VERSION:-}" || { echo "Set --build-arg RADIANT_VERSION" >&2; exit 1; }; \
    git clone -q --depth 1 --branch "v${RADIANT_VERSION}" "${RADIANT_REPO}" /src; \
    export GNUPGHOME="$(mktemp -d)"; \
    gpg --batch --quiet --import /keys/*.asc; \
    git -C /src verify-tag --raw "v${RADIANT_VERSION}" 2>&1 \
        | grep -q "^\[GNUPG:\] VALIDSIG ${RADIANT_SIGNER_FPR} " \
        || { echo "v${RADIANT_VERSION} is not signed by ${RADIANT_SIGNER_FPR}" >&2; exit 1; }

WORKDIR /src
RUN cmake -B build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_RADIANT_QT=OFF \
        -DBUILD_RADIANT_TX=OFF \
        -DBUILD_LIBRADIANTCONSENSUS=OFF \
        -DENABLE_UPNP=OFF \
 && cmake --build build --target radiantd radiant-cli \
 && install -D -m 0755 build/src/radiantd /out/usr/local/bin/radiantd \
 && install -D -m 0755 build/src/radiant-cli /out/usr/local/bin/radiant-cli \
 && strip /out/usr/local/bin/*

FROM ${UBUNTU_IMAGE}
ARG RADIANT_VERSION
ARG DEBIAN_FRONTEND=noninteractive
LABEL org.opencontainers.image.title="Radiant Core" \
      org.opencontainers.image.version="${RADIANT_VERSION}" \
      org.opencontainers.image.source="https://github.com/Radiant-Core/radiant-core-docker" \
      org.opencontainers.image.licenses="MIT"

RUN apt-get update \
 && apt-get install -y --no-install-recommends tini \
        libboost-chrono1.83.0 libboost-filesystem1.83.0 libboost-thread1.83.0 \
        libevent-2.1-7t64 libevent-pthreads-2.1-7t64 libssl3t64 libdb5.3++t64 libzmq5 \
 && rm -rf /var/lib/apt/lists/* \
 && (userdel -r ubuntu 2>/dev/null || true) \
 # A new named volume takes this owner, so the node can write to it
 && install -d -o 1000 -g 1000 /data /data/radiant

COPY --from=build /out/ /
COPY --chmod=0755 entrypoint.sh /usr/local/bin/entrypoint.sh

ENV RADIANT_DATA=/data/radiant \
    HOME=/data
# P2P, RPC, ZMQ
EXPOSE 7333 7332 29000
USER 1000:1000
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
