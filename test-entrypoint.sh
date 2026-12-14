#!/bin/sh
set -eu

cd "$(dirname "$0")"
tmpdir=$(mktemp -d)
trap 'rm -f "$tmpdir/okteto" "$tmpdir/actual" "$tmpdir/expected"; rmdir "$tmpdir"' EXIT

# Record exactly one argument per line without deploying a preview.
cat > "$tmpdir/okteto" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$ACTUAL"
EOF
chmod +x "$tmpdir/okteto"

run_action() {
  env -i PATH="$tmpdir:$PATH" ACTUAL="$tmpdir/actual" \
    GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main \
    GITHUB_REPOSITORY=owner/repo GITHUB_SERVER_URL=https://github.com \
    RUNNER_DEBUG="${RUNNER_DEBUG:-0}" "${SHELL_UNDER_TEST:-sh}" ./entrypoint.sh "$@" > /dev/null
}

variables="FOO=\"bar baz\", OTHER='single quoted',PLAIN=a  b,EMPTY=,EQ=a=b,LITERAL=*"
RUNNER_DEBUG=0 run_action demo 5m '' "$variables" 'my manifest.yml' '' info false 'a,b'
printf '%s\n' preview deploy demo --log-level info --scope global --branch=main \
  --repository=https://github.com/owner/repo --sourceUrl=https://github.com/owner/repo/pull/ \
  --timeout=5m --var 'FOO=bar baz' --var 'OTHER=single quoted' --var 'PLAIN=a  b' \
  --var EMPTY= --var EQ=a=b --var 'LITERAL=*' --file 'my manifest.yml' \
  --label a --label b --dependencies=false --wait > "$tmpdir/expected"
diff -u "$tmpdir/expected" "$tmpdir/actual"

RUNNER_DEBUG=1 run_action demo '' personal '' '' feature warn true ''
printf '%s\n' preview deploy demo --log-level debug --scope personal --branch=feature \
  --repository=https://github.com/owner/repo --sourceUrl=https://github.com/owner/repo/pull/ \
  --dependencies --wait > "$tmpdir/expected"
diff -u "$tmpdir/expected" "$tmpdir/actual"

RUNNER_DEBUG=0 run_action demo '' '' '' '' '' '' '' ''
printf '%s\n' preview deploy demo --scope global --branch=main \
  --repository=https://github.com/owner/repo --sourceUrl=https://github.com/owner/repo/pull/ \
  --wait > "$tmpdir/expected"
diff -u "$tmpdir/expected" "$tmpdir/actual"
