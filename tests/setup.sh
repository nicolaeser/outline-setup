#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root=$PWD
cp generate-env.sh "$work/"
cd "$work"

generate() {
  env -i PATH="$PATH" "$@" ./generate-env.sh --yes --force >run.log 2>&1
}

reject() {
  if generate "$@"; then
    echo "Expected the generator to reject invalid settings." >&2
    exit 1
  fi
}

reject
reject OUTLINE_URL=https://wiki.example.org OUTLINE_PORT=65536
[[ ! -e .env ]]

generate OUTLINE_URL=https://wiki.example.org
[[ ! -e .env.example ]]
grep -qx 'OUTLINE_PORT=3000' .env
grep -qx "OUTLINE_OIDC_DISPLAY_NAME='OpenID Connect'" .env
if [[ -f $root/.env.example ]]; then
  grep '^OUTLINE_' "$root/.env.example" > reference
  sed -E 's/^(OUTLINE_[A-Z_]+=)[0-9a-f]{64}$/\1generate-a-random-value/;s|^OUTLINE_URL=.*|OUTLINE_URL=|' .env > defaults
  cmp reference defaults
fi

sample="test's #\$value"
generate OUTLINE_URL=https://wiki.example.org/ \
  OUTLINE_SMTP_HOST=mail.example.org OUTLINE_SMTP_PORT=465 \
  OUTLINE_SMTP_FROM_EMAIL=wiki@example.org OUTLINE_SMTP_USERNAME=wiki \
  OUTLINE_SMTP_PASSWORD="$sample" OUTLINE_OIDC_ISSUER_URL=https://login.example.org \
  OUTLINE_OIDC_CLIENT_ID=wiki OUTLINE_OIDC_CLIENT_SECRET="$sample"
if grep -Fq "$sample" run.log; then exit 1; fi
grep -qx 'OUTLINE_SMTP_SECURE=true' .env
grep -qx 'OUTLINE_URL=https://wiki.example.org' .env
[[ $(grep -Ec '^[A-Z_]+=[0-9a-f]{64}$' .env) == 4 ]]
echo 'CUSTOM_SETTING=keep' >> .env
cp .env original
mkdir -p data/outline/postgres/18
reject OUTLINE_SECRET_KEY="$(printf '%064d' 0)"
reject OUTLINE_DB_USER=another
reject OUTLINE_SMTP_HOST=other.example.org
reject OUTLINE_OIDC_ISSUER_URL=https://other.example.org
cmp original .env

generate
cmp original .env.bak
cmp original .env
echo 'OUTLINE_NEW_SETTING=custom' >> .env
generate
grep -qx 'OUTLINE_NEW_SETTING=custom' .env
grep -qx 'CUSTOM_SETTING=keep' .env
if command -v docker >/dev/null; then
  cp "$root/docker-compose.yml" .
  docker compose config --quiet
fi
echo "Setup tests passed."
