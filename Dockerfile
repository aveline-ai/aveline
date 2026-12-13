# Aveline v2's production image: a Mix release, built in one stage and run
# in a slim Debian. Docker Hub tags:
#   https://hub.docker.com/r/hexpm/elixir/tags (the builder)
#   https://hub.docker.com/_/debian (the runner)
# The versions match .tool-versions.
ARG ELIXIR_VERSION=1.19.2
ARG OTP_VERSION=28.5.0.2
ARG DEBIAN_VERSION=bookworm-20260610-slim

ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}"
ARG RUNNER_IMAGE="debian:${DEBIAN_VERSION}"

FROM ${BUILDER_IMAGE} AS builder

# Build tools, and Node.js for the Elm and esbuild asset build.
RUN apt-get update -y && apt-get install -y build-essential git curl \
  && curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
  && apt-get install -y nodejs \
  && apt-get clean && rm -f /var/lib/apt/lists/*_*

WORKDIR /app

RUN mix local.hex --force && mix local.rebar --force

ENV MIX_ENV="prod"

# The session cookie is `secure` unless an http-only self-hosted build
# (docker compose on localhost) turns it off here; it is fixed at compile
# time (config/config.exs, :session_secure).
ARG SESSION_COOKIE_SECURE="true"
ENV SESSION_COOKIE_SECURE=$SESSION_COOKIE_SECURE

COPY mix.exs mix.lock ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config

# npm packages for the asset build (Elm, esbuild, the tooltip library).
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund

# Compile-time config before the deps compile, so a config change
# recompiles them.
COPY config/config.exs config/${MIX_ENV}.exs config/
RUN mix deps.compile

COPY priv priv
COPY lib lib
COPY assets assets

# Tailwind's binary, then the stylesheet, the Elm bundle and the digests.
RUN mix tailwind.install --if-missing && mix assets.deploy

RUN mix compile --warnings-as-errors

# runtime.exs changes need no recompile.
COPY config/runtime.exs config/
COPY rel rel
RUN mix release

FROM ${RUNNER_IMAGE}

RUN apt-get update -y && \
  apt-get install -y libstdc++6 openssl libncurses5 locales ca-certificates \
  && apt-get clean && rm -f /var/lib/apt/lists/*_*

RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && locale-gen
ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

WORKDIR "/app"
RUN chown nobody /app
ENV MIX_ENV="prod"

COPY --from=builder --chown=nobody:root /app/_build/${MIX_ENV}/rel/aveline ./

USER nobody

# Migrations run before the server (bin/migrate; compose runs both).
CMD ["/app/bin/server"]
