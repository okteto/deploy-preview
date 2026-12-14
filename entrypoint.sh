#!/bin/sh
set -e

name=$1
timeout=$2
scope=$3
variables=$4
file=$5
branch=$6
log_level=$7
dependencies=$8
labels=$9

if [ -z "$name" ]; then
  echo "Preview environment name is required"
  exit 1
fi

if [ -z "$scope" ]; then
  scope=global
fi

if [ ! -z "$OKTETO_CA_CERT" ]; then
   echo "Custom certificate is provided"
   cert_file=$(mktemp)
   # echo, not printf: dash's echo expands \n, so a secret stored on one line with \n escapes keeps working.
   echo "$OKTETO_CA_CERT" > "$cert_file"
   # One block that doesn't parse makes OpenSSL drop the whole bundle, so check every block before appending.
   # crl2pkcs7 parses them the way OpenSSL loads the bundle, and -print_certs lists the certificates among them, if any.
   if ! openssl crl2pkcs7 -nocrl -certfile "$cert_file" 2>/dev/null | openssl pkcs7 -print_certs -noout 2>/dev/null | grep -q '^subject='; then
     echo "OKTETO_CA_CERT is not a valid PEM certificate"
     exit 1
   fi
   # Append to the bundle: update-ca-certificates would rebuild it from the base image's list, which still has the distrusted eMudhra roots.
   cat "$cert_file" >> /etc/ssl/certs/ca-certificates.crt
   rm "$cert_file"
fi

if [ -z "$branch" ]; then
  if [ "${GITHUB_EVENT_NAME}" = "pull_request" ]; then
    branch=${GITHUB_HEAD_REF}
  else
    branch=${GITHUB_REF#refs/heads/}
  fi
fi

if [ -z "$branch" ]; then
  echo "fail to detect branch name"
  exit 1
fi

repository=$GITHUB_REPOSITORY

# Keep each CLI argument separate, including values containing whitespace.
set --
if [ -n "$timeout" ]; then
  set -- "$@" "--timeout=$timeout"
fi

while read -r variable; do
  [ -n "$variable" ] || continue
  # Strip matching quotes around the value without evaluating its contents.
  case "$variable" in
    *=*)
      value=${variable#*=}
      case "$value" in
        \"*\"|\'*\')
          value=${value#?}
          variable="${variable%%=*}=${value%?}"
          ;;
      esac
      ;;
  esac
  set -- "$@" --var "$variable"
done <<EOF
$(printf '%s\n' "$variables" | tr ',' '\n')
EOF

if [ -n "$file" ]; then
  set -- "$@" --file "$file"
fi

while read -r label; do
  [ -n "$label" ] || continue
  set -- "$@" --label "$label"
done <<EOF
$(printf '%s\n' "$labels" | tr ',' '\n')
EOF

if [ "$dependencies" = "false" ]; then
  set -- "$@" --dependencies=false
elif [ "$dependencies" = "true" ]; then
  set -- "$@" --dependencies
fi

export OKTETO_DISABLE_SPINNER=1
if [ "${GITHUB_EVENT_NAME}" = "pull_request" ]; then
  number=$(jq '[ .number ][0]' $GITHUB_EVENT_PATH)
elif [ "${GITHUB_EVENT_NAME}" = "repository_dispatch" ]; then
  number=$(jq '[ .client_payload.pull_request.number ][0]' $GITHUB_EVENT_PATH)
fi

# https://docs.github.com/en/actions/monitoring-and-troubleshooting-workflows/enabling-debug-logging
# https://docs.github.com/en/actions/learn-github-actions/variables#default-environment-variables
if [ "${RUNNER_DEBUG}" = "1" ]; then
  log_level=debug
fi

set -- --scope "$scope" "--branch=$branch" "--repository=${GITHUB_SERVER_URL}/${repository}" \
  "--sourceUrl=${GITHUB_SERVER_URL}/${repository}/pull/${number}" "$@" --wait
if [ -n "$log_level" ]; then
  set -- --log-level "$log_level" "$@"
fi

echo "running: okteto preview deploy $name"
ret=0
okteto preview deploy "$name" "$@" || ret=1

if [ -z "$number" ] || [ "$number" = "null" ]; then
  echo "No pull-request defined, skipping notification."
  exit $ret
fi

if [ -n "$GITHUB_TOKEN" ]; then
  if [ $ret = 1 ]; then
    message=$(/message $name 1)
  else
    message=$(/message $name 0)
  fi
  /notify-pr.sh "$message" $GITHUB_TOKEN $name
fi

if [ $ret = 1 ]; then
  exit 1
fi
