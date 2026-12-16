# scripts/commit-check/Dockerfile — the throwaway Linux box that scripts/check-commit.sh
# runs a commit's checks in. Tool versions live here and nowhere else.
# Same base as the `tests` job (ubuntu 26.04); runs as uid 1001 `runner` with
# password-less sudo, like a GitHub runner. No git user is configured (as on a runner).
FROM node:26-bookworm-slim AS node
FROM docker:cli AS dockercli
# The stock caddy:2-alpine has no rate_limit directive, so it cannot read this repo's
# Caddyfile (validate.yml's old `caddy` job was always red for that reason). Build the
# same binary caddy/Dockerfile builds: stock caddy plus the rate-limit module.
FROM caddy:2-builder-alpine AS caddy
RUN xcaddy build --with github.com/mholt/caddy-ratelimit
FROM ghcr.io/gitleaks/gitleaks:v8.30.1 AS gitleaks
FROM koalaman/shellcheck:v0.9.0 AS shellcheck

FROM ubuntu:26.04
ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 CI=true FY_REQUIRE_PQ=1

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      libatomic1 age bash bc ca-certificates coreutils curl findutils git gawk grep sed \
      jq libc-bin locales logrotate openssh-client openssl perl procps python3 \
      python3-jsonschema python3-pip python3-venv rsync sudo util-linux xxd zstd xz-utils tar gzip bzip2 file \
 && rm -rf /var/lib/apt/lists/*

COPY --from=node /usr/local /usr/local
COPY --from=dockercli /usr/local/bin/docker /usr/local/bin/docker
COPY --from=dockercli /usr/local/libexec/docker/cli-plugins/docker-compose /usr/local/libexec/docker/cli-plugins/docker-compose
COPY --from=caddy /usr/bin/caddy /usr/local/bin/caddy
COPY --from=gitleaks /usr/bin/gitleaks /usr/local/bin/gitleaks
COPY --from=shellcheck /bin/shellcheck /usr/local/bin/shellcheck

# The repo's own sanctioned installer confirms a schema validator. It finds python3+jsonschema
# (apt, above), the one the GitHub runner had, and so does not install ajv, which is stricter.
COPY scripts/setup-schema-validator.sh /opt/commit-check/setup-schema-validator.sh
# Supplementary groups like a GitHub runner: tests/install-notify-route needs one.
RUN useradd --uid 1001 --create-home --shell /bin/bash --groups adm,users runner \
 && echo 'runner ALL=(ALL) NOPASSWD:ALL' >/etc/sudoers.d/runner \
 && chmod 0440 /etc/sudoers.d/runner \
 && bash /opt/commit-check/setup-schema-validator.sh

COPY scripts/commit-check/run-checks.sh /opt/commit-check/run-checks.sh
USER runner
WORKDIR /home/runner
ENTRYPOINT ["bash", "/opt/commit-check/run-checks.sh"]
