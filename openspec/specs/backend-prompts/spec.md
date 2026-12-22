# backend-prompts Specification

## Purpose

Defines the web API behaviour that every backend build prompt produces, so that the frontend, proxy and Keycloak setup
work unchanged with any of them, and what the Fastify prompt adds.

## Requirements

### Requirement: Backends expose the same API

Every backend prompt SHALL produce `GET /api/health`, `GET /api/me`, `GET /api/auth/login`, `GET /api/auth/callback` and
`POST /api/auth/logout`, on port 8080. Status codes, redirects, cookie attributes and the body of a successful `/api/me`
SHALL be the same for each backend.

#### Scenario: Frontend switches backend

- **WHEN** the frontend is pointed from one backend to the other with the same Keycloak realm
- **THEN** login, the identity it shows, and logout work without a frontend change

#### Scenario: Anonymous identity request

- **WHEN** `GET /api/me` is called without a session
- **THEN** the answer is 401

#### Scenario: Logout with GET

- **WHEN** `GET /api/auth/logout` is called
- **THEN** the answer is 405 and the session is still valid

### Requirement: Tokens stay on the server

A backend SHALL keep access, refresh and ID tokens only on the server. The browser SHALL receive an opaque random
session value in an `HttpOnly`, `SameSite=Lax`, host-only cookie, and the database SHALL hold only a hash of that value.

#### Scenario: After login

- **WHEN** a user completes the login
- **THEN** no response, redirect or cookie contains a token issued by Keycloak

#### Scenario: Revoked session

- **WHEN** a session cookie is reused after logout
- **THEN** `GET /api/me` answers 401

#### Scenario: Access token expired

- **WHEN** a request arrives with a valid session whose access token has expired and whose refresh token has not
- **THEN** the token is refreshed on the server and the request succeeds

#### Scenario: Several requests need the same refresh

- **WHEN** parallel requests, on one or more replicas, arrive with the same expired access token
- **THEN** all of them succeed, even when each refresh token works only once

### Requirement: Login resists forged and replayed requests

Login SHALL use PKCE with S256 and SHALL bind the callback to the browser that started it. `returnTo` SHALL be limited
to paths on the application's own origin. Login and callback SHALL be rate-limited for each client.

#### Scenario: Callback from another browser

- **WHEN** the callback arrives without the matching login cookie
- **THEN** the user is redirected to the app root and no session is created

#### Scenario: Return address on another site

- **WHEN** login is started with a `returnTo` of `//evil.example` or `https://evil.example`
- **THEN** the user returns to the application's own origin

#### Scenario: Expired or reused code

- **WHEN** Keycloak rejects the authorization code
- **THEN** the user is redirected to the app root, not shown a server error

### Requirement: The Fastify backend runs TypeScript without a build

`fastify-webapi` SHALL produce an application that Node runs from its TypeScript source, in development and in
production. Type checking SHALL be a separate gate that also rejects syntax Node cannot strip.

#### Scenario: Production start

- **WHEN** the production image starts
- **THEN** Node runs the `.ts` entry file and no compiled output exists

#### Scenario: Unsupported syntax

- **WHEN** an `enum` is added to the source
- **THEN** the typecheck gate fails

### Requirement: The Fastify backend uses plain SQL safely

`fastify-webapi` SHALL access Postgres through `@fastify/postgres` without an ORM. Every value SHALL be passed as a
query parameter. Schema changes SHALL be numbered SQL files that are applied once, in order, before the server accepts
requests.

#### Scenario: Several replicas start together

- **WHEN** two instances start at the same time against an empty database
- **THEN** each migration is applied exactly once and both instances start

#### Scenario: Migration fails

- **WHEN** a migration fails
- **THEN** the application exits with an error and does not serve requests

### Requirement: The Fastify backend validates its input and configuration

Every route SHALL declare schemas for its input and its responses. The application SHALL refuse to start when required
configuration is missing or invalid, and SHALL name the setting without printing its value.

#### Scenario: Missing setting

- **WHEN** the application starts without its Postgres connection string
- **THEN** it exits with an error naming that setting

#### Scenario: Undeclared response field

- **WHEN** a handler returns a field that its response schema does not declare
- **THEN** that field is not sent

### Requirement: Logs contain no credentials

`fastify-webapi` SHALL write structured JSON logs in production, and SHALL NOT log cookies, authorization headers,
tokens, authorization codes or client secrets.

#### Scenario: Login is logged

- **WHEN** a login, callback, refresh or logout is logged at any level
- **THEN** the log lines contain no cookie value, token or authorization code

### Requirement: The Fastify backend survives an identity provider outage

When Keycloak cannot be reached or does not answer, `fastify-webapi` SHALL answer requests that need it with 503 within
seconds, SHALL log the reason, and SHALL keep the user's session. It SHALL wait for Keycloak when it starts first.

#### Scenario: Outage while a token needs refreshing

- **WHEN** Keycloak does not answer while a session's token is being refreshed
- **THEN** the answer is 503, and the same session works again once Keycloak is back

#### Scenario: Keycloak starts later

- **WHEN** the application starts a minute before Keycloak does
- **THEN** it waits, and then starts normally

### Requirement: The Fastify backend is tested without and with a database

`fastify-webapi` SHALL provide fast tests that need no Docker, with a line-coverage threshold of 90%, and integration
tests that run the SQL and the migrations against a real Postgres.

#### Scenario: Fast tests

- **WHEN** the test script runs on a machine without Docker
- **THEN** it passes, and fails if line coverage drops below 90%

#### Scenario: Broken query

- **WHEN** a query names a column that does not exist
- **THEN** the integration tests fail
