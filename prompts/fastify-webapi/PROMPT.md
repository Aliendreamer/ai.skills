---
name: fastify-webapi
description:
  "Build a production-shaped Fastify backend in TypeScript that Node runs without a build — the same web API as
  dotnet-webapi: Keycloak login through @fastify/oauth2, server-side sessions with real revocation, plain SQL on
  Postgres, node:test with a coverage gate. Installs the mcollina Fastify, OAuth, Node and TypeScript skills."
type: prompt
tags: [fastify, nodejs, typescript, postgres, keycloak, backend, auth]
agents: [claude, codex, cursor, gemini, copilot]
version: 0.2.0
appPattern: fastify-backend
author: Aliendreamer
---

# Fastify Backend — house build template (plain SQL + server-side sessions)

A reusable build playbook for the **Node.js API** we build: Fastify + TypeScript that Node runs directly, Postgres with
plain SQL, Keycloak as the IdP, and **sessions kept on the server** (tokens never reach the browser; logout revokes the
session). It exposes the same API as `dotnet-webapi`, so `fe-ssr-tanstack` and the `nx-monorepo` proxy work with either.
Follow it top to bottom.

The code below was run as written against Postgres 18 and Keycloak 26. Copy it, then build the rest around it.

## How Claude must work on this

- **Ask me for one thing first** (STEP 0), then build everything.
- **Use Serena** for ALL code search/reading/editing (`get_symbols_overview`, `find_symbol`, `read_file`, `list_dir`,
  symbol edits) — never raw grep/sed/cat for code.
- **Use OpenSpec** if the repo uses it: `/opsx:propose` → `/opsx:apply` → `openspec validate <name> --strict` → archive.
  Otherwise implement directly.
- Conventional commits, **lowercase subject** (commitlint `subject-case`). Don't push or open PRs unless asked.
- Verify with real runs and tests before claiming done.

## STEP 0 — ask, then stop and wait

Ask me for **exactly one value**: the **BE project name** → package `<be-name>` (kebab-case). Derive a lowercase `<slug>`
for hosts (`app.<slug>.localhost`), cookies and the Keycloak client (`<slug>_api`). In an `nx-monorepo` workspace both
come from its app name: the package must be `<app-name>-backend`, because the Docker files install it by that name.

## Agent tooling & quality gate

Set this up right after `package.json` exists.

### `mcollina` skills

They come from [`mcollina/skills`](https://github.com/mcollina/skills) (MIT). **Show me the command and wait for my OK
before running it.**

```bash
npx -y skills@1.12.1 add "mcollina/skills#80b0da77af6efaed18e8741d9905cac5b95ead08" \
  --skill fastify-best-practices --skill oauth --skill node --skill nodejs-core --skill typescript-magician \
  --agent claude-code --copy -y
```

Change `--agent` for another agent. Commit the installed skill folders and `skills-lock.json`. If I decline, skip it and
say so in the final report.

This template builds login and sessions the way the `oauth` skill teaches. Add its exceptions to the repo's agent
instruction file (`CLAUDE.md`, `AGENTS.md`, …):

> Follow the installed Fastify, OAuth and Node skills, except:
>
> - Logout is `POST /api/auth/logout` and also ends the Keycloak session. Never make it a `GET`.
> - No token ever reaches the browser: not in a cookie, a URL or a response. Tokens live in the server-side session.
> - Sessions are stored in Postgres (`src/data/sessions.ts`), not Redis.
> - Import `typebox`, not `@sinclair/typebox`: the current type provider needs it.

### Quality gate

These are the fast checks. With the `setup-flow` skill, give it this list for `gates.txt`, and a Stop hook runs them
whenever the agent tries to finish. Without it, run them yourself before every "done".

```text
pnpm typecheck
pnpm lint
pnpm check
pnpm test
pnpm knip
```

In an `nx-monorepo` workspace use its single command instead: `pnpm nx affected -t lint check typecheck test knip`.
`pnpm integration-test` needs Docker, so it stays in CI and in the final verification.

## Outcome (what exists when done)

- `GET /api/me` returns `{id, subject, email, roles[]}` for a signed-in user; `401` when anonymous.
- `GET /api/auth/login?returnTo=` → Keycloak (PKCE) → `GET /api/auth/callback` fills a **server-side** session and sets an
  opaque `<slug>_sid` HttpOnly cookie, then returns to `returnTo`.
- `POST /api/auth/logout` deletes the session and ends the Keycloak one → the old cookie gets `401`. `GET` → `405`.
- An expired access token is refreshed on the server, unnoticed by the browser.
- `GET /api/health` → `200`, or `503` when the database is down. API docs at `/api/docs`, outside production only.

## Stack (pin exact versions; bump to current at build time)

Node 24 or later runs the `.ts` files directly: **no build step, no `dist/`**. That rules out syntax Node cannot strip
(`enum`, `namespace`, constructor parameter properties); `erasableSyntaxOnly` makes the typecheck reject it. Imports use
the real file name, with `.ts`.

### `package.json`

```json
{
  "name": "<be-name>",
  "version": "0.1.0",
  "private": true,
  "type": "module",
  "engines": {
    "node": ">=24"
  },
  "scripts": {
    "dev": "node --watch src/main.ts | pino-pretty",
    "start": "node src/main.ts",
    "test": "node --test --experimental-test-coverage --test-coverage-lines=90 --test-coverage-include=src/**/*.ts \"test/unit/**/*.test.ts\"",
    "integration-test": "node --test \"test/integration/**/*.test.ts\"",
    "coverage": "node --test --experimental-test-coverage --test-coverage-include=src/**/*.ts \"test/**/*.test.ts\"",
    "typecheck": "tsc",
    "lint": "eslint .",
    "check": "prettier --check .",
    "knip": "knip"
  },
  "dependencies": {
    "@fastify/cookie": "11.1.5",
    "@fastify/cors": "11.4.3",
    "@fastify/helmet": "13.2.1",
    "@fastify/jwt": "10.2.9",
    "@fastify/oauth2": "8.3.3",
    "@fastify/postgres": "6.1.3",
    "@fastify/rate-limit": "11.3.0",
    "@fastify/sensible": "6.0.8",
    "@fastify/session": "11.2.2",
    "@fastify/swagger": "9.10.0",
    "@fastify/type-provider-typebox": "6.3.1",
    "@fastify/under-pressure": "9.2.2",
    "@scalar/fastify-api-reference": "1.88.0",
    "async-cache-dedupe": "3.4.0",
    "close-with-grace": "2.5.0",
    "env-schema": "8.0.2",
    "fastify": "5.12.9",
    "fastify-plugin": "6.0.1",
    "get-jwks": "11.0.3",
    "pg": "8.23.1",
    "postgrator": "8.0.1",
    "typebox": "1.4.9"
  },
  "devDependencies": {
    "@eslint/js": "10.0.1",
    "@testcontainers/postgresql": "12.2.3",
    "@types/node": "25.9.2",
    "@types/pg": "8.23.1",
    "eslint": "10.4.1",
    "knip": "6.56.0",
    "pino-pretty": "13.2.0",
    "prettier": "3.8.4",
    "typescript": "6.0.3",
    "typescript-eslint": "8.76.0"
  }
}
```

- TypeScript stays on 6.0.x until `typescript-eslint` supports 7.
- `pnpm-workspace.yaml`: `minimumReleaseAge: 10080`. `@testcontainers/postgresql` brings three optional native builds;
  deny them, or a strict install fails:

  ```yaml
  allowBuilds:
    cpu-features: false
    protobufjs: false
    ssh2: false
  ```

- In an `nx-monorepo` workspace, `husky`, `lint-staged` and `@commitlint/*` live in the root `package.json`.

### `tsconfig.json`

```json
{
  "compilerOptions": {
    "target": "ES2024",
    "module": "NodeNext",
    "moduleResolution": "NodeNext",
    "strict": true,
    "noUncheckedIndexedAccess": true,
    "noEmit": true,
    "allowImportingTsExtensions": true,
    "erasableSyntaxOnly": true,
    "verbatimModuleSyntax": true,
    "skipLibCheck": true,
    "types": ["node"]
  },
  "include": ["src", "test"]
}
```

### `eslint.config.js`

```js
import js from "@eslint/js";
import tseslint from "typescript-eslint";

export default tseslint.config(
  js.configs.recommended,
  tseslint.configs.recommendedTypeChecked,
  {
    languageOptions: {
      parserOptions: {
        projectService: { allowDefaultProject: ["eslint.config.js"] },
        tsconfigRootDir: import.meta.dirname,
      },
    },
    rules: {
      "@typescript-eslint/no-unused-vars": ["error", { varsIgnorePattern: "^_" }],
      // Fastify plugins and hooks are async by contract, whether or not they await.
      "@typescript-eslint/require-await": "off",
    },
  },
  {
    files: ["test/**"],
    rules: {
      // node:test collects these promises itself.
      "@typescript-eslint/no-floating-promises": [
        "error",
        { allowForKnownSafeCalls: [{ from: "package", package: "node:test", name: ["describe", "it", "test"] }] },
      ],
    },
  },
);
```

`.prettierrc.json`: `{ "printWidth": 120 }`. knip needs no config file. When it reports something, delete it; until the
integration tests exist, that includes `@testcontainers/postgresql`.

## Components to build

```text
migrations/001.do.users.sql …   ← numbered SQL, never edited once released
src/
  main.ts                       ← config → migrate → buildApp → listen; clean shutdown
  app.ts                        ← buildApp(config, { data }): registers everything, in order
  config.ts                     ← the ONLY reader of process.env
  issuer.ts                     ← waits for Keycloak before any plugin is registered
  return-to.ts                  ← sanitizeReturnTo
  data/                         ← ALL SQL lives here, one function per query
    index.ts                    ← the one plugin tests replace: decorates users, sessions, databaseIsUp
    migrate.ts, sessions.ts, users.ts
  plugins/oidc.ts               ← cookie + session + oauth2
  plugins/auth.ts               ← token check, refresh, requireUser
  routes/auth.ts, routes/me.ts  ← one file per area, each a plugin
test/
  unit/                         ← no Docker: inject() against buildApp with in-memory data
  integration/                  ← real Postgres, and a slow-starting Keycloak
  support/                      ← testApp, a cookie-keeping browser(), a small in-process OpenID provider
```

- **A new feature** is a repository function in `data/`, a route plugin in `routes/`, and its registration in `app.ts`.
  Protect a route with `onRequest: app.requireUser`, then read `request.currentUser`.
- **Every route declares schemas** for its input and its responses. A field the response schema lacks is not sent.
- **Values only ever reach SQL as `$1` parameters.** Never build a query from strings.

### Configuration — `src/config.ts`

```ts
import { envSchema } from "env-schema";
import { Type, type Static } from "typebox";

const schema = Type.Object({
  NODE_ENV: Type.String({ default: "production" }),
  HOST: Type.String({ default: "0.0.0.0" }),
  PORT: Type.Integer({ default: 8080 }),
  LOG_LEVEL: Type.String({ default: "info" }),
  DATABASE_URL: Type.String({ minLength: 1 }),
  /** A direct connection for migrations. Needed when DATABASE_URL goes through a pooler such as PgBouncer. */
  MIGRATION_DATABASE_URL: Type.Optional(Type.String({ minLength: 1 })),
  /** The realm URL exactly as the browser sees it: it must equal the `iss` claim. */
  KEYCLOAK_ISSUER: Type.String({ minLength: 1 }),
  KEYCLOAK_CLIENT_ID: Type.String({ minLength: 1 }),
  KEYCLOAK_CLIENT_SECRET: Type.String({ minLength: 1 }),
  /** How long to wait for Keycloak at startup. */
  ISSUER_WAIT_SECONDS: Type.Optional(Type.Integer({ default: 120 })),
  APP_BASE_URL: Type.String({ minLength: 1 }),
  SESSION_SECRET: Type.String({ minLength: 32 }),
  SESSION_COOKIE_NAME: Type.String({ minLength: 1 }),
  PKCE_COOKIE_NAME: Type.String({ minLength: 1 }),
  /** Exact origins, comma separated. */
  CORS_ORIGINS: Type.String({ minLength: 1 }),
  /** Whose X-Forwarded-* headers to believe. Never everyone: the rate limit is per client address. */
  TRUSTED_PROXIES: Type.String({ default: "loopback,linklocal,uniquelocal" }),
});

export type Config = Static<typeof schema>;

/** The only place that reads the environment. Throws, naming the setting, when one is missing or invalid. */
export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  return envSchema<Config>({ schema, data: env, dotenv: false });
}
```

### Application — `src/app.ts`, `src/main.ts`, `src/issuer.ts`

`src/app.ts`:

```ts
import cors from "@fastify/cors";
import helmet from "@fastify/helmet";
import rateLimit from "@fastify/rate-limit";
import sensible from "@fastify/sensible";
import swagger from "@fastify/swagger";
import type { TypeBoxTypeProvider } from "@fastify/type-provider-typebox";
import underPressure from "@fastify/under-pressure";
import scalar from "@scalar/fastify-api-reference";
import Fastify, { type FastifyError, type FastifyPluginAsync } from "fastify";
import type { Config } from "./config.ts";
import { waitForIssuer } from "./issuer.ts";
import { auth } from "./plugins/auth.ts";
import { oidc } from "./plugins/oidc.ts";
import { authRoutes } from "./routes/auth.ts";
import { meRoutes } from "./routes/me.ts";

interface Options {
  /** Decorates the app with `users`, `sessions` and `databaseIsUp`. */
  data: FastifyPluginAsync;
  logStream?: NodeJS.WritableStream;
}

export async function buildApp(config: Config, { data, logStream }: Options) {
  const issuer = await waitForIssuer(config.KEYCLOAK_ISSUER, config.ISSUER_WAIT_SECONDS ?? 120);

  const app = Fastify({
    trustProxy: config.TRUSTED_PROXIES.split(","),
    logger: {
      level: config.LOG_LEVEL,
      ...(logStream && { stream: logStream }),
      serializers: {
        // The path only: the query of the callback holds the authorization code.
        req: (request) => ({ method: request.method, path: request.url.split("?")[0], ip: request.ip }),
      },
    },
  }).withTypeProvider<TypeBoxTypeProvider>();

  app.setErrorHandler((error: FastifyError, request, reply) => {
    const status = error.statusCode ?? 500;
    if (status < 500) return reply.code(status).send({ statusCode: status, message: error.message });
    if (status === 503) return reply.code(503).send({ statusCode: 503, message: "Service Unavailable" });
    request.log.error({ err: error }, "request failed");
    return reply.code(500).send({ statusCode: 500, message: "Internal Server Error" });
  });

  await app.register(sensible);
  // The API docs, which exist outside production only, need inline scripts.
  await app.register(helmet, config.NODE_ENV === "production" ? {} : { contentSecurityPolicy: false });
  await app.register(cors, { origin: config.CORS_ORIGINS.split(","), credentials: true });
  await app.register(rateLimit, { global: false });
  await app.register(data);
  await app.register(underPressure, {
    exposeStatusRoute: "/api/health",
    healthCheck: () => app.databaseIsUp(),
    // Without an interval the first answer would count forever.
    healthCheckInterval: 5_000,
  });

  if (config.NODE_ENV !== "production") {
    await app.register(swagger, { openapi: { info: { title: "<slug> API", version: "1" } } });
    app.get("/api/openapi.json", { schema: { hide: true } }, () => app.swagger());
    await app.register(scalar, { routePrefix: "/api/docs" });
  }

  await app.register(oidc, { config });
  await app.register(auth, { config });
  await app.register(authRoutes, { prefix: "/api/auth", config, endSessionEndpoint: issuer.end_session_endpoint });
  await app.register(meRoutes, { prefix: "/api" });
  return app;
}
```

`src/main.ts`:

```ts
import closeWithGrace from "close-with-grace";
import fp from "fastify-plugin";
import { buildApp } from "./app.ts";
import { loadConfig } from "./config.ts";
import { postgresData } from "./data/index.ts";
import { migrate } from "./data/migrate.ts";

const config = loadConfig();
const applied = await migrate(config.MIGRATION_DATABASE_URL ?? config.DATABASE_URL);
const app = await buildApp(config, {
  data: fp(async (instance) => {
    await instance.register(postgresData, { connectionString: config.DATABASE_URL });
  }),
});
app.log.info({ applied }, "migrations done");

closeWithGrace({ delay: 10_000 }, async ({ err }) => {
  if (err) app.log.error({ err }, "stopping after an error");
  await app.close();
});
await app.listen({ host: config.HOST, port: config.PORT });
```

`src/issuer.ts`:

```ts
import { setTimeout as sleep } from "node:timers/promises";

/**
 * Keycloak is often still starting when we are, so ask until it answers. Call this before registering any
 * plugin: Fastify gives a plugin ten seconds to start, and Keycloak needs longer.
 */
export async function waitForIssuer(issuer: string, waitSeconds: number): Promise<{ end_session_endpoint: string }> {
  const deadline = Date.now() + waitSeconds * 1000;
  for (;;) {
    try {
      const response = await fetch(`${issuer}/.well-known/openid-configuration`, {
        signal: AbortSignal.timeout(5_000),
      });
      if (response.ok) return (await response.json()) as { end_session_endpoint: string };
    } catch {
      // not up yet
    }
    if (Date.now() >= deadline) throw new Error(`KEYCLOAK_ISSUER did not answer within ${waitSeconds} seconds`);
    await sleep(1_000);
  }
}
```

### Data — `src/data/`, `migrations/`

`src/data/index.ts`:

```ts
import fastifyPostgres from "@fastify/postgres";
import type fastifySession from "@fastify/session";
import type { FastifyInstance } from "fastify";
import fp from "fastify-plugin";
import { createSessionStore } from "./sessions.ts";
import { createUsers, type Users } from "./users.ts";

declare module "fastify" {
  interface FastifyInstance {
    users: Users;
    sessions: fastifySession.SessionStore;
    databaseIsUp(): Promise<boolean>;
  }
}

const PURGE_EVERY_MS = 60 * 60_000;

/** Everything that talks to Postgres. Tests replace this one plugin. */
export const postgresData = fp(async (app: FastifyInstance, { connectionString }: { connectionString: string }) => {
  await app.register(fastifyPostgres, { connectionString, connectionTimeoutMillis: 5_000 });
  const sessions = createSessionStore(app.pg.pool);
  app.decorate("users", createUsers(app.pg.pool));
  app.decorate("sessions", sessions);
  app.decorate("databaseIsUp", async () => {
    await app.pg.query("SELECT 1");
    return true;
  });

  const timer = setInterval(() => {
    sessions.purge().catch((error: unknown) => app.log.error({ err: error }, "purging sessions failed"));
  }, PURGE_EVERY_MS).unref();
  app.addHook("onClose", async () => clearInterval(timer));
});
```

`src/data/migrate.ts`:

```ts
import { basename } from "node:path";
import { fileURLToPath } from "node:url";
import pg from "pg";
import Postgrator from "postgrator";

const DIRECTORY = fileURLToPath(new URL("../../migrations", import.meta.url));
const LOCK = 7_264_001; // any constant; it only has to be the same in every replica

/** Applies pending migrations. The advisory lock makes a second replica wait instead of racing this one. */
export async function migrate(connectionString: string, directory = DIRECTORY): Promise<string[]> {
  const client = new pg.Client({ connectionString });
  await client.connect();
  try {
    await client.query("SELECT pg_advisory_lock($1)", [LOCK]);
    const postgrator = new Postgrator({
      migrationPattern: `${directory}/*.sql`,
      driver: "pg",
      schemaTable: "schema_version",
      execQuery: (query) => client.query(query),
    });
    return (await postgrator.migrate()).map((migration) => basename(migration.filename));
  } finally {
    await client.end(); // also releases the lock
  }
}
```

`src/data/users.ts`:

```ts
import type { Pool } from "pg";

export interface UserProfile {
  sub: string;
  email: string | null;
  fullName: string | null;
}

export function createUsers(pg: Pool) {
  return {
    /** Creates the user on first sight, and returns the local id. Safe when two requests do it at once. */
    async upsert({ sub, email, fullName }: UserProfile): Promise<number> {
      const { rows } = await pg.query<{ id: number }>(
        `INSERT INTO users (sub, email, full_name) VALUES ($1, $2, $3)
         ON CONFLICT (sub) DO UPDATE
           SET email = EXCLUDED.email, full_name = EXCLUDED.full_name, updated_at = now()
         RETURNING id`,
        [sub, email, fullName],
      );
      const user = rows[0];
      if (!user) throw new Error("upsert returned no user");
      return user.id;
    },
  };
}

export type Users = ReturnType<typeof createUsers>;
```

`src/data/sessions.ts`:

```ts
import { createHash } from "node:crypto";
import type fastifySession from "@fastify/session";
import type { Session } from "fastify";
import type { Pool } from "pg";

const LOGIN_MINUTES = 10;
const METADATA = "__fastifySessionMetadata";

// The browser's cookie carries the session id. Only its hash is stored, so a copy of the table is no login.
const keyOf = (id: string) => createHash("sha256").update(id).digest("hex");

/** A session that is still logging in lives minutes; one with tokens lives as long as it can be refreshed. */
function expiryOf(session: Session): Date | null {
  if (!session.tokens) return new Date(Date.now() + LOGIN_MINUTES * 60_000);
  return session.tokens.refreshExpiresAt === null ? null : new Date(session.tokens.refreshExpiresAt);
}

function generationOf(session: Session, id: string): string {
  return (session as { [METADATA]?: { generation: string } })[METADATA]?.generation ?? id;
}

const gone = () => Object.assign(new Error("The session does not exist or has changed"), { code: "ENOENT" });

/** The @fastify/session store on Postgres. `generation` changes when a session is regenerated. */
export function createSessionStore(pg: Pool): fastifySession.SessionStore & { purge(): Promise<number> } {
  const run = (work: Promise<unknown>, callback: (error?: unknown) => void) => {
    work.then(() => callback(), callback);
  };
  const values = (id: string, session: Session) => [
    keyOf(id),
    generationOf(session, id),
    JSON.stringify(session),
    expiryOf(session),
  ];

  return {
    set(id, session, callback) {
      run(
        pg.query(
          `INSERT INTO sessions (id_hash, generation, data, expires_at) VALUES ($1, $2, $3, $4)
           ON CONFLICT (id_hash) DO UPDATE
             SET generation = EXCLUDED.generation, data = EXCLUDED.data, expires_at = EXCLUDED.expires_at`,
          values(id, session),
        ),
        callback,
      );
    },
    get(id, callback) {
      pg.query<{ data: Session }>(
        "SELECT data FROM sessions WHERE id_hash = $1 AND (expires_at IS NULL OR expires_at > now())",
        [keyOf(id)],
      ).then(({ rows }) => callback(null, rows[0]?.data ?? null), callback);
    },
    compareAndSet(id, expectedGeneration, session, callback) {
      run(
        pg
          .query(
            `UPDATE sessions SET generation = $2, data = $3, expires_at = $4
             WHERE id_hash = $1 AND generation = $5`,
            [...values(id, session), expectedGeneration],
          )
          .then(({ rowCount }) => {
            if (rowCount === 0) throw gone();
          }),
        callback,
      );
    },
    destroy(id, callback) {
      run(pg.query("DELETE FROM sessions WHERE id_hash = $1", [keyOf(id)]), callback);
    },
    async purge() {
      const { rowCount } = await pg.query("DELETE FROM sessions WHERE expires_at <= now()");
      return rowCount ?? 0;
    },
  };
}
```

`migrations/001.do.users.sql`:

```sql
CREATE TABLE users (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  sub text NOT NULL UNIQUE,
  email text,
  full_name text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
```

`migrations/002.do.sessions.sql`:

```sql
CREATE TABLE sessions (
  id_hash text PRIMARY KEY,
  generation text NOT NULL,
  data jsonb NOT NULL,
  expires_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX sessions_expires_at_idx ON sessions (expires_at);
```

### Login and sessions — `src/plugins/`, `src/routes/`

`src/plugins/oidc.ts`:

```ts
import { randomBytes, timingSafeEqual } from "node:crypto";
import cookie from "@fastify/cookie";
import oauth2, { type OAuth2Namespace } from "@fastify/oauth2";
import fastifySession from "@fastify/session";
import type { FastifyInstance } from "fastify";
import fp from "fastify-plugin";
import type { Config } from "../config.ts";

/** What we keep of a login. It lives in the session, on the server, and never reaches the browser. */
export interface Tokens {
  accessToken: string;
  expiresAt: number;
  refreshToken?: string | undefined;
  /** null: the refresh token does not expire. */
  refreshExpiresAt: number | null;
  idToken?: string | undefined;
}

declare module "fastify" {
  interface FastifyInstance {
    oidc: OAuth2Namespace;
  }
  interface Session {
    state?: string | undefined;
    returnTo?: string | undefined;
    tokens?: Tokens | undefined;
  }
}

const same = (a: string, b: string) => a.length === b.length && timingSafeEqual(Buffer.from(a), Buffer.from(b));

/** Sessions, and the login flow that fills them. */
export const oidc = fp(async (app: FastifyInstance, { config }: { config: Config }) => {
  const secure = config.NODE_ENV === "production";
  await app.register(cookie);
  await app.register(fastifySession, {
    secret: config.SESSION_SECRET,
    cookieName: config.SESSION_COOKIE_NAME,
    cookie: { httpOnly: true, sameSite: "lax", path: "/", secure },
    store: app.sessions,
    saveUninitialized: false,
    rolling: false,
  });
  await app.register(oauth2, {
    name: "oidc",
    scope: ["openid", "profile", "email"],
    credentials: {
      client: { id: config.KEYCLOAK_CLIENT_ID, secret: config.KEYCLOAK_CLIENT_SECRET },
      http: { timeout: 5_000 }, // there is no limit by default, and every request would wait
    },
    discovery: { issuer: config.KEYCLOAK_ISSUER },
    callbackUri: `${config.APP_BASE_URL}/api/auth/callback`,
    pkce: "S256",
    cookie: { secure },
    verifierCookieName: config.PKCE_COOKIE_NAME,
    redirectStateCookieName: `${config.PKCE_COOKIE_NAME}_state`,
    // The state belongs to the browser session that started the login, and is used once.
    generateStateFunction: (request) => (request.session.state = randomBytes(24).toString("base64url")),
    checkStateFunction: (request) => {
      const expected = request.session.state;
      const { state } = request.query as { state?: string };
      request.session.state = undefined;
      return !!expected && !!state && same(state, expected);
    },
  });
});
```

`src/plugins/auth.ts`:

```ts
import { setTimeout as sleep } from "node:timers/promises";
import fastifyJwt, { type TokenOrHeader } from "@fastify/jwt";
import type { Token } from "@fastify/oauth2";
import { createCache } from "async-cache-dedupe";
import type { FastifyInstance, FastifyRequest } from "fastify";
import fp from "fastify-plugin";
import buildGetJwks from "get-jwks";
import type { Config } from "../config.ts";
import type { UserProfile } from "../data/users.ts";
import type { Tokens } from "./oidc.ts";

interface Claims {
  typ?: string;
  sub: string;
  email?: string;
  name?: string;
  realm_access?: { roles?: string[] };
}

interface CurrentUser {
  id: number;
  subject: string;
  email: string | null;
  roles: string[];
}

declare module "@fastify/jwt" {
  interface FastifyJWT {
    payload: Claims;
    user: Claims;
  }
}

declare module "fastify" {
  interface FastifyInstance {
    /** onRequest hook for every route that needs a signed-in user. */
    requireUser: (request: FastifyRequest) => Promise<void>;
  }
  interface FastifyRequest {
    currentUser: CurrentUser;
  }
}

const LEEWAY_MS = 10_000;

export function toTokens(token: Token, previous?: Tokens): Tokens {
  const refreshSeconds = (token as { refresh_expires_in?: number }).refresh_expires_in ?? 0;
  return {
    accessToken: token.access_token,
    expiresAt: Date.now() + token.expires_in * 1000,
    // Keep the old refresh token only when the provider did not rotate it.
    refreshToken: token.refresh_token ?? previous?.refreshToken,
    refreshExpiresAt: refreshSeconds > 0 ? Date.now() + refreshSeconds * 1000 : null,
    idToken: token.id_token ?? previous?.idToken,
  };
}

/**
 * True when the answer was no: a refused refresh token, or a session that is gone. Any other error means the
 * provider could not be asked, and the user must not look logged out because of that.
 */
function isRefusal(error: unknown): boolean {
  const { code, output } = error as { code?: string; output?: { statusCode: number } };
  return code === "ENOENT" || (output !== undefined && output.statusCode < 500);
}

const isFresh = (tokens: Tokens | undefined) => !!tokens && tokens.expiresAt - LEEWAY_MS > Date.now();

/** get-jwks has a `timeout` option, but Node's fetch ignores it. */
const noAnswer = () =>
  sleep(5_000, undefined, { ref: false }).then(() => {
    throw new Error("no answer within 5 seconds");
  });

export const auth = fp(async (app: FastifyInstance, { config }: { config: Config }) => {
  const jwks = buildGetJwks({ issuersWhitelist: [config.KEYCLOAK_ISSUER], providerDiscovery: true });
  const keyErrors = new WeakMap<FastifyRequest, unknown>();
  await app.register(fastifyJwt, {
    decode: { complete: true },
    secret: async (request: FastifyRequest, token: TokenOrHeader) => {
      const { header, payload } = token as unknown as {
        header: { kid: string; alg: string };
        payload: { iss: string };
      };
      try {
        return await Promise.race([
          jwks.getPublicKey({ kid: header.kid, alg: header.alg, domain: payload.iss }),
          noAnswer(),
        ]);
      } catch (error) {
        const { code } = error as { code?: string };
        if (code !== "JWK_NOT_FOUND" && code !== "DOMAIN_NOT_ALLOWED") keyErrors.set(request, error);
        throw error;
      }
    },
    verify: {
      algorithms: ["RS256"],
      allowedIss: config.KEYCLOAK_ISSUER,
      allowedAud: config.KEYCLOAK_CLIENT_ID,
      requiredClaims: ["sub", "exp", "iss", "aud"],
      // A caller's own bearer token, or else the one in the session.
      extractToken: (request) =>
        request.headers.authorization?.replace(/^Bearer /i, "") ?? request.session.tokens?.accessToken,
    },
  });

  const cache = createCache({ ttl: 300, storage: { type: "memory" } }).define(
    "userId",
    { serialize: (profile: UserProfile) => profile },
    (profile: UserProfile) => app.users.upsert(profile),
  );

  function unavailable(request: FastifyRequest, error: unknown) {
    request.log.error({ reason: (error as Error).message }, "the identity provider could not be reached");
    return app.httpErrors.serviceUnavailable();
  }

  // One refresh per session at a time in this process; the other requests wait for its result. The tokens are
  // stored before anyone gets them: a refresh token may work only once, so nobody may find the old one later.
  const refreshing = new Map<string, Promise<Tokens>>();
  function refresh({ session }: FastifyRequest, tokens: Tokens): Promise<Tokens> {
    const id = session.sessionStoreId;
    let pending = refreshing.get(id);
    if (!pending) {
      pending = app.oidc
        .getNewAccessTokenUsingRefreshToken({ refresh_token: tokens.refreshToken } as Token, {})
        .then(async ({ token }) => {
          const fresh = toTokens(token, tokens);
          session.tokens = fresh;
          await session.save();
          return fresh;
        })
        .finally(() => refreshing.delete(id));
      refreshing.set(id, pending);
    }
    return pending;
  }

  async function keepFresh(request: FastifyRequest): Promise<void> {
    const { tokens } = request.session;
    if (!tokens?.refreshToken || isFresh(tokens)) return;
    try {
      request.session.tokens = await refresh(request, tokens);
    } catch (error) {
      if (!isRefusal(error)) throw unavailable(request, error);
      // Another replica may have used the refresh token first, and be about to store the result.
      for (let attempt = 0; attempt < 5 && !isFresh(request.session.tokens); attempt += 1) {
        if (attempt > 0) await sleep(200);
        await request.session.reload().catch(() => {});
      }
    }
  }

  app.decorateRequest("currentUser");
  app.decorate("requireUser", async (request: FastifyRequest) => {
    if (!request.headers.authorization) await keepFresh(request);
    try {
      await request.jwtVerify();
    } catch {
      if (keyErrors.has(request)) throw unavailable(request, keyErrors.get(request));
      throw app.httpErrors.unauthorized();
    }
    // An ID token has our audience too, and logout puts one in a URL. Only an access token is a credential.
    if (request.user.typ !== "Bearer") throw app.httpErrors.unauthorized();
    const { sub, email = null, name = null, realm_access } = request.user;
    const id = await cache.userId({ sub, email, fullName: name });
    request.currentUser = { id, subject: sub, email, roles: realm_access?.roles ?? [] };
  });
});
```

`src/routes/auth.ts`:

```ts
import type { FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { Type } from "typebox";
import type { Config } from "../config.ts";
import { toTokens } from "../plugins/auth.ts";
import { sanitizeReturnTo } from "../return-to.ts";

const limited = { rateLimit: { max: 20, timeWindow: "1 minute" } };
const redirect = { 302: Type.Null() };

export const authRoutes: FastifyPluginAsyncTypebox<{ config: Config; endSessionEndpoint: string }> = async (
  app,
  { config, endSessionEndpoint },
) => {
  const home = `${config.APP_BASE_URL}/`;

  // The logout form posts an empty urlencoded body, which Fastify answers with 415 unless it knows the type.
  app.addContentTypeParser("application/x-www-form-urlencoded", { parseAs: "string" }, (_request, _body, done) =>
    done(null, undefined),
  );

  app.get(
    "/login",
    {
      config: limited,
      schema: {
        tags: ["auth"],
        querystring: Type.Object({ returnTo: Type.Optional(Type.String()) }),
        response: redirect,
      },
    },
    async (request, reply) => {
      request.session.returnTo = sanitizeReturnTo(request.query.returnTo);
      return reply.redirect(await app.oidc.generateAuthorizationUri(request, reply));
    },
  );

  app.get(
    "/callback",
    {
      config: limited,
      schema: {
        tags: ["auth"],
        querystring: Type.Object({ code: Type.Optional(Type.String()), state: Type.Optional(Type.String()) }),
        response: redirect,
      },
    },
    async (request, reply) => {
      const { returnTo } = request.session;
      try {
        const { token } = await app.oidc.getAccessTokenFromAuthorizationCodeFlow(request, reply);
        await request.session.regenerate(); // a session id planted before the login is now worthless
        request.session.tokens = toTokens(token);
      } catch (error) {
        // Never log the error itself: it carries the request to the token endpoint.
        request.log.warn({ reason: (error as Error).message }, "login failed");
        return reply.redirect(home);
      }
      return reply.redirect(new URL(sanitizeReturnTo(returnTo), config.APP_BASE_URL).href);
    },
  );

  app.post("/logout", { schema: { tags: ["auth"], response: redirect } }, async (request, reply) => {
    const idToken = request.session.tokens?.idToken;
    await request.session.destroy();
    reply.clearCookie(config.SESSION_COOKIE_NAME, { path: "/" });
    if (!idToken) return reply.redirect(home);
    const url = new URL(endSessionEndpoint);
    url.searchParams.set("client_id", config.KEYCLOAK_CLIENT_ID);
    url.searchParams.set("id_token_hint", idToken);
    url.searchParams.set("post_logout_redirect_uri", config.APP_BASE_URL);
    return reply.redirect(url.href);
  });

  app.get("/logout", { schema: { hide: true } }, async (_request, reply) => {
    reply.header("allow", "POST");
    throw app.httpErrors.methodNotAllowed();
  });
};
```

`src/routes/me.ts`:

```ts
import type { FastifyPluginAsyncTypebox } from "@fastify/type-provider-typebox";
import { Type } from "typebox";

const Me = Type.Object({
  id: Type.Integer(),
  subject: Type.String(),
  email: Type.Union([Type.String(), Type.Null()]),
  roles: Type.Array(Type.String()),
});

export const meRoutes: FastifyPluginAsyncTypebox = async (app) => {
  app.get(
    "/me",
    { onRequest: app.requireUser, schema: { tags: ["identity"], response: { 200: Me } } },
    async (request, reply) => {
      reply.header("cache-control", "no-store");
      return request.currentUser;
    },
  );
};
```

`src/return-to.ts`:

```ts
/** Keeps a post-login path on our own origin: one leading slash, no backslash, no control characters. */
export function sanitizeReturnTo(value: string | undefined): string {
  if (!value || !/^\/(?![/\\])/.test(value)) return "/";
  // eslint-disable-next-line no-control-regex -- control characters are what this rejects
  return /[\\\u0000-\u001f\u007f]/.test(value) ? "/" : value;
}
```

### Settings per environment

| Setting | Local (behind the app host) | Production |
| --- | --- | --- |
| `NODE_ENV` | `development` | `production` (also the default) |
| `KEYCLOAK_ISSUER` | `http://app.<slug>.localhost/auth/realms/<Realm>` | the same path on the app host |
| `KEYCLOAK_CLIENT_ID` | `<slug>_api` | `<slug>_api` |
| `APP_BASE_URL`, `CORS_ORIGINS` | `http://app.<slug>.localhost` | the app origin |
| `SESSION_COOKIE_NAME` | `<slug>_sid` | `__Host-<slug>_sid` |
| `PKCE_COOKIE_NAME` | `<slug>_pkce` | `__Host-<slug>_pkce` |
| `DATABASE_URL`, `SESSION_SECRET`, `KEYCLOAK_CLIENT_SECRET` | dev values | from the secret store |
| `MIGRATION_DATABASE_URL` | not set | only behind a pooler: the direct address, from the secret store |

To run it as a public API without a frontend host, use the API's own origin for `APP_BASE_URL` and the redirect URI, and
list the browser's origin in `CORS_ORIGINS`.

### `apps/backend/Dockerfile` (workspace: build context = repo root)

```dockerfile
# Production image: Node runs the TypeScript source, so there is no build stage. Build context = repo root.
FROM node:24-alpine AS deps
RUN corepack enable
WORKDIR /app
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml .npmrc ./
COPY apps/backend/package.json apps/backend/package.json
RUN pnpm --filter <be-name> install --prod --frozen-lockfile --ignore-scripts --config.minimumReleaseAge=0

FROM node:24-alpine
ENV NODE_ENV=production
WORKDIR /app
COPY --from=deps /app ./
COPY apps/backend/package.json apps/backend/package.json
COPY apps/backend/src apps/backend/src
COPY apps/backend/migrations apps/backend/migrations
USER node
WORKDIR /app/apps/backend
EXPOSE 8080
CMD ["node", "src/main.ts"]
```

The workspace's Fastify files include a root `.dockerignore`. Standalone, the context is the project itself: drop the
`apps/backend/` prefixes and the `--filter`, and add a `.dockerignore` with `node_modules`, `.git` and `.env*`.

## Tests

**Fast tests need no Docker.** `testApp()` builds the real app with an in-memory `data` plugin (`MemoryStore` from
`@fastify/session`, a fake `users`), and collects the log lines. The OpenID provider in `test/support/` is a `node:http`
server with discovery, keys, token and logout addresses that signs RS256 tokens and **checks the PKCE verifier**, so the
login runs for real. Cover:

- anonymous `401`; login returns to `returnTo` with the query intact; identity; `cache-control: no-store`
- the browser gets one opaque cookie: HttpOnly, `SameSite=Lax`, `Path=/`, no `Domain`; no token in any response
- the session cookie from before the login is useless after it
- `returnTo` of `//evil.example`, `https://evil.example`, `/\evil.example`, a control character → the app root
- a callback in another browser, a rejected code → the app root and no session; a replayed callback → the app root, and
  the session the user already has is kept
- logout by an empty form POST; the old cookie → `401`; `GET` → `405` with the session intact
- three parallel requests with an expired token → one refresh; a rejected refresh once the access token has expired →
  `401`; another replica refreshed first, or is still storing the result → its token is used
- make the provider accept each refresh token **once**, or these tests prove nothing
- a returnTo with Cyrillic in it → an encoded `Location`, not a `500`
- the provider down during a refresh or a key lookup → `503`, and the same session works again afterwards
- tokens with the wrong audience, issuer, signature or expiry, and an ID token → `401`
- the 21st login in a minute → `429`, for that client only
- **the captured log contains no token, code, cookie or secret**
- `__Host-` cookies are `Secure` in production; a missing setting is named, and an invalid one never shows its value
- health `503` when the database is down; unknown origins get no CORS header; an unexpected error reveals nothing

**Integration tests** (`postgres:18-alpine` through Testcontainers): two `migrate()` calls at once apply each file
once; a broken migration rejects; a parallel upsert gives one user; the session store hashes ids, refuses a stale
`compareAndSet`, ignores and purges expired rows; the app starts when Keycloak answers only after 11 seconds; it
recovers when the database was down while it started; and a provider that accepts connections but never answers gives
a `503` within seconds, for the refresh and for the key lookup.

The coverage threshold counts files the fast tests load. `src/data/` and `main.ts` are covered by the integration tests
and the running stack.

## CRITICAL gotchas (each cost real debugging — bake them in)

1. **Wait for Keycloak before registering plugins.** Fastify gives each plugin ten seconds to start. Waiting inside one
   ends in `AVV_ERR_PLUGIN_EXEC_TIMEOUT` whenever Keycloak is the slower of the two.
2. **The logout form needs a content type parser.** A form POST is `application/x-www-form-urlencoded`, and Fastify
   answers `415` to a type it has no parser for, even with an empty body.
3. **Fastify logs the full URL by default**, and the callback URL holds the authorization code. Keep the `req` serializer.
4. **Audience is always checked.** Keycloak does not add the API's client to `aud` by itself: the realm needs an audience
   mapper on the client (`nx-monorepo`'s realm has one). Without it every login ends in `401`.
5. **`@fastify/session` needs a store with `compareAndSet`.** Stores written for express-session lack it.
6. **Secure cookies need `X-Forwarded-Proto` from the edge.** In production `@fastify/session` silently sets no cookie on
   a request it believes is HTTP. Do not "fix" that by trusting every proxy: the rate limit counts client addresses.
7. **An error handler must let `503` through**, or a failed health check becomes a `500`.
8. **Never log the error from the token exchange itself**, only its message: the object carries the request.
9. **Store refreshed tokens before handing them out.** With refresh token rotation the old one works once. If the new
   tokens reach the database only when the response is sent, a parallel request finds the used one and is logged out.
10. **A Keycloak outage is a `503`, never a `401`, and it is quick.** A `401` sends every signed-in user to a login page
    that is down too. Neither `@fastify/oauth2` nor `get-jwks` stops waiting by itself (the latter's `timeout` option does
    nothing with Node's `fetch`), so a frozen Keycloak would freeze every request. Keep both five-second limits.
11. **An ID token has your audience as well.** Check that `typ` is `Bearer`, or the `id_token_hint` in the logout URL is
    a working credential for anyone who reads the proxy's log.
12. **`under-pressure` needs `healthCheckInterval`.** Without it, one failed check at startup answers `503` until a
    restart.
13. **Session cookies are not JWTs.** To end a session early, delete its row; the next request gets `401`.
14. **Migrations need a direct database connection.** The advisory lock belongs to a session, and PgBouncer's transaction
    pooling doesn't keep one. Through it, two replicas migrate at the same time, one crashes, and the lock can stay
    held. Behind a pooler, set `MIGRATION_DATABASE_URL` to Postgres itself.

## Infrastructure to run it

PostgreSQL and a Keycloak realm served under `/auth` on the app host: confidential client `<slug>_api`, redirect URI
`http://app.<slug>.localhost/api/auth/callback`, PKCE `S256`, an `oidc-audience-mapper` that adds `<slug>_api` to the
access token, and roles `Admin` and `User`. For the full stack, use the `nx-monorepo` skeleton with its Fastify backend
files instead of writing compose by hand.

## Verify before claiming done

- The five gate commands and `pnpm integration-test` pass.
- Against the running stack: log in (`testuser`/`Test123!`) → `GET /api/me` → `200`; without the cookie → `401`;
  `GET /api/auth/logout` → `405`; `POST` it → Keycloak and back; the old cookie → `401`; the next login asks for the
  password again.
- Set `tokens.expiresAt` to `0` in the session's row → the next two parallel requests succeed, with a new access token.
- `docker logs` of the backend contains no `eyJ`, no `code=` and no cookie value.
- The production image starts with `node src/main.ts`, contains no compiled output, applies the migrations once when two
  containers start together, and exits with code 0 within a second of `docker stop`.

## Suggested build order

1. `package.json`, agent tooling and quality gate; (if OpenSpec) propose the spec. 2. `config.ts`, `return-to.ts`,
   migrations and `data/`, with the integration tests. 3. `test/support/`, then `issuer.ts`, `plugins/`, `routes/` and
   `app.ts`, test by test. 4. `main.ts` and the `Dockerfile`. 5. Run it against the stack, with login, refresh and
   revocation.
