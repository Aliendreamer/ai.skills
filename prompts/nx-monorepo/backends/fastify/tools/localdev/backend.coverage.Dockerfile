# Coverage run of the Fastify backend for the instrumented E2E run: the same start command as production,
# under c8. c8 writes its report when the server exits; flush-backend-coverage.sh makes it exit.
# Build context = repo root.
FROM node:24-alpine

RUN corepack enable && npm install --global c8@12.0.0
WORKDIR /app
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml .npmrc ./
COPY apps/backend/package.json apps/backend/package.json
RUN pnpm --filter <app-name>-backend install --prod --frozen-lockfile --ignore-scripts --config.minimumReleaseAge=0
COPY apps/backend/src apps/backend/src
COPY apps/backend/migrations apps/backend/migrations

WORKDIR /app/apps/backend
EXPOSE 8080
# e2e-coverage.sh expects the report under this name.
CMD ["sh", "-c", "c8 --reporter=cobertura --reports-dir=/cov --include='src/**' node src/main.ts; mv /cov/cobertura-coverage.xml /cov/backend.cobertura.xml"]
