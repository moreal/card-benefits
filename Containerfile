# Builds the card-api server (api/ + its engine/ dependency). The web app is
# a static Vite build deployed separately to GitHub Pages — see
# .github/workflows/deploy-web.yml — and is not part of this image.
#
# GHC/cabal versions must track .github/workflows/ci.yml's matrix so the
# image is built with the same compiler CI tests against.
FROM haskell:9.12.2-slim-bookworm AS builder
WORKDIR /build

RUN apt-get update \
    && apt-get install -y --no-install-recommends zlib1g-dev pkg-config \
    && rm -rf /var/lib/apt/lists/*

# Dependency layer: only the .cabal/project files, so this is cached across
# builds until a dependency actually changes.
COPY cabal.project cabal.project.freeze ./
COPY engine/card-engine.cabal engine/card-engine.cabal
COPY api/card-api.cabal api/card-api.cabal
RUN cabal update \
    && cabal build all --only-dependencies

COPY engine engine
COPY api api
RUN cabal build exe:card-api \
    && cp "$(cabal list-bin exe:card-api)" /build/card-api \
    && strip /build/card-api

FROM debian:bookworm-slim AS runtime
WORKDIR /app

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates libgmp10 zlib1g \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --no-create-home --uid 10001 card-api

COPY --from=builder /build/card-api /usr/local/bin/card-api
# card-api loads its catalog from these directories at startup (see
# api/app/Main.hs); CARD_DB_PATH defaults to an in-memory run history.
COPY fixtures/cards fixtures/cards
COPY fixtures/scenarios fixtures/scenarios

ENV PORT=8080 \
    CARD_FIXTURES_DIR=/app/fixtures/cards \
    SCENARIO_FIXTURES_DIR=/app/fixtures/scenarios \
    CARD_DB_PATH=:memory:

USER card-api
EXPOSE 8080
CMD ["card-api"]
