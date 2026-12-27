FROM node:24-bookworm-slim AS node_runtime
FROM postgres:17.7-bookworm
COPY --from=node_runtime /usr/local/ /usr/local/
ENV PATH="/usr/lib/postgresql/17/bin:${PATH}"
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && rm -r /var/lib/apt/lists/*
WORKDIR /app
COPY package.json pnpm-workspace.yaml pnpm-lock.yaml ./
COPY apps/server/package.json apps/server/package.json
COPY apps/server/src apps/server/src
COPY apps/server/scripts apps/server/scripts
COPY apps/server/migrations apps/server/migrations
COPY packages packages
COPY infra/db infra/db
RUN corepack pnpm install --filter @honome/server... --prod --frozen-lockfile
USER postgres
ENTRYPOINT ["node"]
