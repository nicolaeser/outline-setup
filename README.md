# Outline setup

Run [Outline](https://www.getoutline.com/) on one Docker host with PostgreSQL 18, Redis 8 and local file storage. Only the app publishes a port, bound to `127.0.0.1:3000` by default. A reverse proxy on the host handles HTTPS.

## Quick start

Use Bash 3.2+, [Docker Engine 28+](https://docs.docker.com/engine/network/port-publishing/) and [Docker Compose 2.23.1+](https://docs.docker.com/reference/compose-file/configs/). Point a dedicated domain at your reverse proxy. **Restrict access to yourself during setup.** The first account becomes an administrator.

```sh
./generate-env.sh
docker compose up -d --wait
docker compose ps
```

Enter the public HTTPS URL, for example `https://wiki.example.com`. Open that URL and create your workspace. Verify sign-in in a private browser window before opening access to your team.

## Reverse proxy

- Forward all paths to `http://127.0.0.1:3000`. Use the host port you chose for `OUTLINE_PORT`.
- Redirect HTTP to HTTPS. Preserve `Host`, set `X-Forwarded-Proto` to `https` and set `X-Forwarded-For` from trusted client information.
- Allow WebSocket upgrades on `/realtime/` and `/collaboration/`. Allow enough request space for uploads (250 MiB by default) plus multipart overhead.

Check the app locally with `curl -fsS http://127.0.0.1:3000/_health`. Expect `OK`.

## Sign-in

- [OpenID Connect](https://docs.getoutline.com/s/hosting/doc/oidc-8CPBm6uC0I) uses issuer discovery. Register `https://wiki.example.com/auth/oidc.callback` with your own domain.
- [SMTP](https://docs.getoutline.com/s/hosting/doc/smtp-cqCJyZGMIB) enables email sign-in links, invitations and notifications.
- If you skip both, register and test a passkey before signing out.

## Configuration

`generate-env.sh` runs on its own with built-in defaults. It creates random keys and passwords and writes a private `.env` next to the script. [.env.example](.env.example) is an optional reference. Outline telemetry defaults to off.

- `./generate-env.sh --force` updates an existing file and saves the previous version as `.env.bak`. Exported settings take precedence over saved values and built-in defaults. Unmanaged single-line `KEY=value` entries are preserved.
- `OUTLINE_URL=https://wiki.example.com ./generate-env.sh --yes` runs without prompts. Replace the example URL. Set `ENV_OUTPUT` to choose another output file.
- Run `docker compose up -d --wait` to apply changes. Use `docker compose config --quiet` to validate without printing credentials.

### Add a setting

For a local change, add a value such as `OUTLINE_LOG_LEVEL=warn` to `.env` and map it in an ignored `docker-compose.override.yml` file.

```yaml
services:
  app:
    environment:
      LOG_LEVEL: ${OUTLINE_LOG_LEVEL:-info}
```

For a shared setting, register the default with `setting OUTLINE_LOG_LEVEL info` in `generate-env.sh`. For an interactive prompt, add `ask OUTLINE_LOG_LEVEL "Log level" required` alongside the other prompts. Append `secret` to mask sensitive input. Document the default in `.env.example` and map it under the intended service in `docker-compose.yml`.

Run `./tests/setup.sh` to check generation and updates in a temporary directory.

## Backups and upgrades

Keep an encrypted off-host copy of `.env` and `data/outline/` together. The directory holds PostgreSQL, Redis and uploaded files. For a consistent file backup, stop the stack with `docker compose down`, copy both, then run `docker compose up -d --wait`. Preserve file ownership on restore. Losing `OUTLINE_SECRET_KEY` makes encrypted data unreadable.

Before upgrading, back up the installation and review the [Outline release notes](https://github.com/outline/outline/releases). Set `OUTLINE_VERSION` to the desired tag, then run `docker compose pull app` and `docker compose up -d --wait`.
