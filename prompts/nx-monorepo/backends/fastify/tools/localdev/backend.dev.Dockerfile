# Local-dev image for the Fastify backend: Node runs the TypeScript source and restarts on changes.
# Build context = repo root (the backend is a pnpm workspace package and needs the root manifests).
# Source is NOT copied — docker-compose bind-mounts apps/backend and keeps node_modules in anonymous
# volumes. We copy only the manifests to prime `pnpm install` so the first dev start is fast.
FROM node:24-alpine

RUN corepack enable
WORKDIR /app

# Manifests only: warm the install layer (override the 7-day cooldown for this pinned, frozen install).
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml .npmrc ./
COPY apps/backend/package.json apps/backend/package.json
RUN pnpm --filter <app-name>-backend install --frozen-lockfile --ignore-scripts --config.minimumReleaseAge=0

WORKDIR /app/apps/backend
EXPOSE 8080
# `node --watch` relies on file events, which reach the container on Linux and WSL2. On a mount that does not
# forward them (a Windows path, some Docker Desktop setups) run `stack.sh restart backend` after an edit.
CMD ["node", "--watch", "src/main.ts"]
