# syntax=docker/dockerfile:1
#
# dynamodb service worker image — the DynamoDB service built on the lean gRPC
# worker bridge. The bridge dials over gRPC and runs the bash entrypoint on
# each package-exec action; this image adds the cloud tooling the DynamoDB
# steps need and bakes the service in, so the channel needs no cmdline.
FROM public.ecr.aws/nullplatform/scopes/worker-bridge:2.0.11

# Tooling the DynamoDB workflows call (the bridge base stays minimal on
# purpose): aws + gomplate from apk. bash, jq, np, base64 and curl ship in the
# base.
RUN apk add --no-cache aws-cli gomplate

# OpenTofu >= 1.10 — the service inits its S3 backend with use_lockfile=true,
# which needs tofu 1.10+. alpine only packages 1.7.x, so pull the official
# static binary for the build arch.
ARG TOFU_VERSION=1.13.11
ARG TARGETARCH
RUN curl -fsSL "https://github.com/opentofu/opentofu/releases/download/v${TOFU_VERSION}/tofu_${TOFU_VERSION}_linux_${TARGETARCH}.tar.gz" \
      | tar -xz -C /usr/local/bin tofu \
    && tofu version

# Bake the service in and point the bridge at its entrypoint + service path.
# Bake the service in. --chown so the files belong to the uid this image runs
# as: `np` chmods the action script in place at runtime, and a root-owned tree
# would be read-only for the non-root user.
COPY --chown=10001:10001 . /app/pkg
ENV NP_PACKAGE_NAME=dynamodb \
    NP_SERVICE_PATH=/app/pkg/dynamodb \
    NP_SCOPE_ENTRYPOINT=/app/pkg/dynamodb/entrypoint/entrypoint

# Hand HOME to the runtime user. The RUN steps above ran as root with HOME
# already set to /home/app by the base, so tools invoked at build time left
# root-owned config and cache dirs there (tofu: ~/.terraform.d, az: ~/.azure)
# that the non-root user could not write to at runtime.
RUN chown -R 10001:10001 /home/app

# Drop root for the runtime. Everything above installs as root, as usual; the
# base (worker-bridge 2.0.0+) ships the app user, np on PATH and a writable
# HOME, and leaves the switch to each image. Numeric on purpose: k8s
# admission with runAsNonRoot resolves USER to a numeric id to prove it
# isn't root, and a name doesn't satisfy that check.
USER 10001:10001
