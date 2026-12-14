#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"

output=${ENV_OUTPUT:-.env}
force=false
interactive=false
[[ -t 0 ]] && interactive=true

fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

for arg in "$@"; do
  case "$arg" in
    -f|--force) force=true ;;
    -y|--yes) interactive=false ;;
    -h|--help)
      cat <<EOF
Usage: $0 [--force] [--yes]
  -f, --force  Update an existing file and save a .bak copy
  -y, --yes    Use environment variables and defaults without prompting

Set OUTLINE_URL for unattended setup. ENV_OUTPUT selects the output file
(default .env, relative to the script directory).
EOF
      exit 0 ;;
    *) fail "Unknown option $arg" ;;
  esac
done

[[ ! -L $output && ! -d $output && ${output##*/} != .env.example ]] || fail "Invalid output file"
if [[ -f $output ]] && ! $force; then
  fail "$output already exists. Use --force to update it."
fi

quote="'"
escaped_quote="\\'"
parse_value() {
  local value=${1#*=}
  value=${value%$'\r'}
  case "$value" in
    \'*\') value=${value:1:${#value}-2}; value=${value//"$escaped_quote"/$quote} ;;
    \"*\") value=${value:1:${#value}-2} ;;
  esac
  printf '%s' "$value"
}

keys=()
setting() {
  local key=$1 value=${2-} saved
  keys+=("$key")
  printf -v "supplied_$key" '%s' "${!key+x}"
  if [[ -f $output ]] && saved=$(grep "^$key=" "$output" | tail -n 1); then
    value=$(parse_value "$saved")
  fi
  printf -v "old_$key" '%s' "$value"
  [[ -n ${!key+x} ]] || printf -v "$key" '%s' "$value"
}

setting OUTLINE_VERSION 1.13.0
setting OUTLINE_URL
setting OUTLINE_PORT 3000
setting OUTLINE_TIMEZONE Europe/Berlin
setting OUTLINE_LANGUAGE de_DE
setting OUTLINE_TELEMETRY false
setting OUTLINE_UPLOAD_MAX_SIZE 262144000

setting OUTLINE_SECRET_KEY
setting OUTLINE_UTILS_SECRET
setting OUTLINE_DB_USER outline
setting OUTLINE_DB_NAME outline
setting OUTLINE_DB_PASSWORD
setting OUTLINE_REDIS_PASSWORD

setting OUTLINE_OIDC_ISSUER_URL
setting OUTLINE_OIDC_CLIENT_ID
setting OUTLINE_OIDC_CLIENT_SECRET
setting OUTLINE_OIDC_DISPLAY_NAME "OpenID Connect"

setting OUTLINE_SMTP_HOST
setting OUTLINE_SMTP_PORT 587
setting OUTLINE_SMTP_SECURE false
setting OUTLINE_SMTP_USERNAME
setting OUTLINE_SMTP_PASSWORD
setting OUTLINE_SMTP_FROM_EMAIL

changed() {
  local previous=old_$1
  [[ ${!previous} != "${!1}" ]]
}

clear_saved() {
  local key supplied
  for key in "$@"; do
    supplied=supplied_$key
    [[ -n ${!supplied} ]] || printf -v "$key" '%s' ''
  done
}

valid_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 )); }
valid_url() {
  [[ $1 =~ ^https://[a-zA-Z0-9.-]+(:([0-9]+))?$ ]] || return 1
  [[ -z ${BASH_REMATCH[2]:-} ]] || valid_port "${BASH_REMATCH[2]}"
}

validate() {
  local value=$1
  case "$2" in
    port) valid_port "$value" || echo "Enter a port between 1 and 65535." ;;
    url) valid_url "$value" || echo "Enter an HTTPS URL without a path, e.g. https://wiki.example.com." ;;
    issuer) [[ -z $value || $value =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[^[:space:]?#]*)?$ ]] || echo "Enter an HTTPS issuer URL." ;;
    tag) [[ $value =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || echo "Invalid image tag." ;;
    identifier) [[ $value =~ ^[A-Za-z_][A-Za-z0-9_]{0,62}$ ]] || echo "Invalid PostgreSQL identifier." ;;
    language) [[ $value =~ ^[a-z]{2}_[A-Z]{2}$ ]] || echo "Enter a locale such as de_DE or en_US." ;;
    timezone) [[ $value =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || echo "Enter a time zone such as Europe/Berlin." ;;
    size) [[ $value =~ ^[1-9][0-9]*$ ]] || echo "Enter a positive number of bytes." ;;
    boolean) [[ $value == true || $value == false ]] || echo "Enter true or false." ;;
    host) [[ -z $value || $value =~ ^[A-Za-z0-9.-]+$ ]] || echo "Enter a hostname without a port." ;;
    email) [[ $value =~ ^[^[:space:]@]+@[^[:space:]@]+$ ]] || echo "Enter an email address." ;;
    required) [[ -n $value ]] || echo "A value is required." ;;
    optional) ;;
    *) echo "Unknown validation rule $2." ;;
  esac
}

ask() {
  local key=$1 label=$2 rule=$3 value input hint error
  value=${!key}
  while true; do
    if $interactive; then
      hint=$value
      if [[ ${4:-} == secret && -n $value ]]; then hint="set"; fi
      printf '  %s%s > ' "$label" "${hint:+ [$hint]}" >&2
      if [[ ${4:-} == secret ]]; then
        IFS= read -rs input || exit 130
        printf '\n' >&2
      else
        IFS= read -r input || exit 130
      fi
      if [[ $input == - && ( $rule == optional || $rule == host || $rule == issuer ) ]]; then
        value=''
      elif [[ -n $input ]]; then
        value=$input
      fi
    fi
    [[ $rule != url ]] || value=${value%/}
    error=$(validate "$value" "$rule")
    [[ -n $error ]] || break
    $interactive || fail "$key: $error"
    printf '  %s\n' "$error" >&2
  done
  printf -v "$key" '%s' "$value"
}

section() { if $interactive; then printf '\n%s\n' "$1" >&2; fi; }

secret() {
  local key=$1 value=${!1}
  if [[ -z $value || $value == generate-a-random-value ]]; then
    if $initialized; then
      fail "Existing database detected. Restore $key from the original .env."
    fi
    value=$(head -c 32 /dev/urandom | od -An -v -tx1 | tr -d ' \n')
    [[ ${#value} == 64 ]] || fail "Could not generate $key."
    printf -v "$key" '%s' "$value"
  fi
  case "$key" in
    OUTLINE_SECRET_KEY) [[ $value =~ ^[A-Fa-f0-9]{64}$ ]] || fail "$key must contain 64 hex characters." ;;
    *_PASSWORD) [[ $value =~ ^[A-Za-z0-9._~-]+$ ]] || fail "Use URL-safe characters for $key (letters, digits, . _ ~ -)." ;;
  esac
}

write_setting() {
  local key=$1 value=${!1}
  if [[ $value == *$'\n'* || $value == *$'\r'* || $value == *\\ ]]; then
    fail "$key contains a line break or ends in a backslash."
  fi
  if [[ $value =~ ^[A-Za-z0-9_./:@%+=,~-]*$ ]]; then
    printf '%s=%s\n' "$key" "$value"
  else
    printf "%s='%s'\n" "$key" "${value//"$quote"/$escaped_quote}"
  fi
}

write_env() {
  local key
  tmp=$(mktemp "$output.XXXXXX")
  trap 'rm -f "$tmp"' EXIT
  {
    for key in "${keys[@]}"; do
      write_setting "$key"
    done
    if [[ -f $output ]]; then
      awk -F= -v keys=" ${keys[*]} " '/^[A-Za-z_][A-Za-z0-9_]*=/ && !index(keys, " " $1 " ")' "$output"
    fi
  } >"$tmp"
  if [[ -f $output ]]; then
    backup=$(mktemp "$output.bak.XXXXXX")
    cat "$output" >"$backup"
    mv -f "$backup" "$output.bak"
  fi
  mv -f "$tmp" "$output"
  trap - EXIT
  printf 'Saved %s. Back it up with your data.\n' "$output"
}

section "Outline · Enter keeps the current value. Type - to clear optional fields."
ask OUTLINE_URL "Public HTTPS URL" url
ask OUTLINE_PORT "Host port on 127.0.0.1" port
ask OUTLINE_VERSION "Outline image tag" tag
ask OUTLINE_TIMEZONE "Time zone" timezone
ask OUTLINE_LANGUAGE "Language" language
ask OUTLINE_UPLOAD_MAX_SIZE "Upload limit in bytes" size
ask OUTLINE_TELEMETRY "Send anonymous usage statistics" boolean

initialized=false
if [[ -d data/outline/postgres && ( ! -r data/outline/postgres || -n $(ls -A data/outline/postgres) ) ]]; then
  initialized=true
fi
if $initialized && [[ -f $output ]]; then
  for key in OUTLINE_SECRET_KEY OUTLINE_DB_USER OUTLINE_DB_NAME OUTLINE_DB_PASSWORD; do
    if changed "$key"; then
      fail "Existing database detected. Refusing to replace $key."
    fi
  done
fi

if $initialized; then
  for key in OUTLINE_DB_USER OUTLINE_DB_NAME; do
    error=$(validate "${!key}" identifier)
    [[ -z $error ]] || fail "$key: $error"
  done
else
  section "PostgreSQL"
  ask OUTLINE_DB_USER "Database user" identifier
  ask OUTLINE_DB_NAME "Database name" identifier
fi
secret OUTLINE_SECRET_KEY
secret OUTLINE_UTILS_SECRET
secret OUTLINE_DB_PASSWORD
secret OUTLINE_REDIS_PASSWORD

section "OpenID Connect · optional, callback $OUTLINE_URL/auth/oidc.callback"
ask OUTLINE_OIDC_ISSUER_URL "Issuer URL" issuer
if [[ -n $OUTLINE_OIDC_ISSUER_URL ]]; then
  if changed OUTLINE_OIDC_ISSUER_URL; then
    clear_saved OUTLINE_OIDC_CLIENT_ID OUTLINE_OIDC_CLIENT_SECRET
  fi
  ask OUTLINE_OIDC_CLIENT_ID "Client ID" required
  if changed OUTLINE_OIDC_CLIENT_ID; then clear_saved OUTLINE_OIDC_CLIENT_SECRET; fi
  ask OUTLINE_OIDC_CLIENT_SECRET "Client secret" required secret
  ask OUTLINE_OIDC_DISPLAY_NAME "Sign-in button label" required
else
  # shellcheck disable=SC2034
  OUTLINE_OIDC_CLIENT_ID='' OUTLINE_OIDC_CLIENT_SECRET=''
fi

section "Email · optional, for sign-in links, invitations and notifications"
ask OUTLINE_SMTP_HOST "SMTP host" host
if [[ -n $OUTLINE_SMTP_HOST ]]; then
  ask OUTLINE_SMTP_PORT "SMTP port" port
  if changed OUTLINE_SMTP_PORT && [[ -z $supplied_OUTLINE_SMTP_SECURE ]]; then
    # shellcheck disable=SC2153,SC2034
    case "$OUTLINE_SMTP_PORT" in
      465) OUTLINE_SMTP_SECURE=true ;;
      587) OUTLINE_SMTP_SECURE=false ;;
    esac
  fi
  ask OUTLINE_SMTP_SECURE "Implicit TLS (465 true, 587 false)" boolean
  ask OUTLINE_SMTP_FROM_EMAIL "Sender email address" email
  ask OUTLINE_SMTP_USERNAME "SMTP username (optional)" optional
  if [[ -n $OUTLINE_SMTP_USERNAME ]]; then
    if changed OUTLINE_SMTP_HOST || changed OUTLINE_SMTP_USERNAME; then clear_saved OUTLINE_SMTP_PASSWORD; fi
    ask OUTLINE_SMTP_PASSWORD "SMTP password" required secret
  else
    OUTLINE_SMTP_PASSWORD=''
  fi
else
  # shellcheck disable=SC2034
  OUTLINE_SMTP_USERNAME='' OUTLINE_SMTP_PASSWORD='' OUTLINE_SMTP_FROM_EMAIL=''
fi

if [[ -z $OUTLINE_SMTP_HOST && -z $OUTLINE_OIDC_ISSUER_URL ]]; then
  printf 'No SMTP or OIDC configured. Register and test a passkey before signing out.\n' >&2
fi
if $interactive; then
  printf '\nOutline %s · %s → http://127.0.0.1:%s\n' "$OUTLINE_VERSION" "$OUTLINE_URL" "$OUTLINE_PORT" >&2
  printf 'OIDC: %s · SMTP: %s\n' "${OUTLINE_OIDC_ISSUER_URL:-off}" "${OUTLINE_SMTP_HOST:-off}" >&2
  read -rp "Write $output? [Y/n] " answer || exit 130
  case "$answer" in ''|j|J|ja|y|Y|yes) ;; *) echo "Nothing written."; exit 1 ;; esac
fi
write_env
