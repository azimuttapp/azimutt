# Azimutt Gateway

Small Node server to proxy database connections and enable browsers to access database features.

The other way is to use the [desktop app](../extensions/desktop) for this, keeping everything local and accessing local databases.


## Set Up

- copy `.env.example` to `.env` and adapt values
- run `pnpm install` to install dependencies
- start dev server with `pnpm start`


## Env vars

Loaded from `.env` file, with schema validation

- `CORS_ALLOW_ORIGIN`: websites allowed to use the gateway, separated with a comma: an origin (`https://azimutt.app`), a host (`localhost`, any protocol & port) or `*` for all. Requests from other websites are refused.
- `ALLOWED_HOSTS`: hosts the gateway can be called with, separated with a comma. Set it for local gateways.
- `BLOCK_PRIVATE_NETWORKS`: set it to `true` to refuse databases in private networks (loopback included). Use it for gateways open to everyone, not when the gateway is there to access your private databases.


## Backend API Development

There are a number of handy commands you can run to help with development.

| Command              | Action                                                             |
|----------------------|--------------------------------------------------------------------|
| `pnpm start`          | Run the server in dev mode, automatically restarts on file change |
| `pnpm run build`      | Compile TypeScript to JavaScript                                  |
| `pnpm run preview`    | Start JavaScript from 'build' directory                           |
| `pnpm test`           | Run unit tests (run `pnpm run build` before)                      |
| `pnpm run test:watch` | Run backend tests in watch mode, running on changed test files    |
| `pnpm run lint`       | Run eslint                                                        |
| `pnpm run lint:fix`   | Run eslint in fix mode                                            |


## CI

Run tests on push/PR to `main` branch
Check `.github/workflows/CI.yml`


## Deploy

Digital Ocean uses the `package-lock.json` to deploy, to generate it use `npm i --package-lock-only`.
The `workspace:^` can't be used there...


## Publish

- update `package.json` version & deps
- update lib versions (`pnpm -w run update` + manual)
- update package-lock.json (`npm install`)
- test with `pnpm run dry-publish` and check `azimutt-gateway-x.y.z.tgz` content
- launch `pnpm publish --no-git-checks --access public`

View it on [npm](https://www.npmjs.com/package/@azimutt/gateway).


## Dev

If you need to develop on multiple libs at the same time (ex: want to update a connector and try it through the CLI), depend on local libs but publish & revert before commit.

- Depend on a local lib: `pnpm add <lib>`, ex: `pnpm add @azimutt/models`
- "Publish" lib locally by building it: `pnpm run build`
