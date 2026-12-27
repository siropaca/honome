#!/usr/bin/env bash
set -euo pipefail
port="${HONOME_RESTORE_PORT:-55451}"
if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 55451 || port > 65535 )); then
  echo "復元試験には 55451 以降の空きポートを指定してください。" >&2
  exit 1
fi
root="$(git rev-parse --show-toplevel)"
cd "$root"
scratch="$(mktemp -d)"
container=""
cleanup() {
  if [[ -n "$container" ]]; then docker stop "$container" >/dev/null; fi
  rm -r -- "$scratch"
}
trap cleanup EXIT
container="$(docker run --pull=never --rm -d --name "honome-s2-restore-$(basename "$scratch" | tr '[:upper:]' '[:lower:]')" \
  -p "127.0.0.1:$port:5432" -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17.7)"
export HONOME_RESTORE_CONTAINER="$container"
for attempt in $(seq 1 40); do
  if docker exec "$container" pg_isready -h 127.0.0.1 >/dev/null 2>&1; then break; fi
  sleep 1
done
docker exec "$container" pg_isready -h 127.0.0.1 >/dev/null
cat > "$scratch/pg_dump" <<'TOOL'
#!/usr/bin/env bash
set -euo pipefail
args=()
while (( $# )); do
  if [[ "$1" == "--file" ]]; then output="$2"; shift 2
  else args+=("$1"); shift; fi
done
docker exec -i -e PGDATABASE -e PGUSER -e PGHOST=127.0.0.1 "${HONOME_RESTORE_CONTAINER:?}" \
  pg_dump "${args[@]}" > "${output:?}"
TOOL
cat > "$scratch/pg_restore" <<'TOOL'
#!/usr/bin/env bash
set -euo pipefail
args=("$@")
last="$(($#-1))"
docker exec -i -e PGDATABASE -e PGUSER -e PGHOST=127.0.0.1 "${HONOME_RESTORE_CONTAINER:?}" \
  pg_restore "${args[@]:0:last}" < "${args[last]}"
TOOL
chmod 700 "$scratch/pg_dump" "$scratch/pg_restore"
PATH="$scratch:$PATH" HONOME_RESTORE_DRILL=1 HONOME_TEST_DATABASE_URL="postgresql://postgres@127.0.0.1:$port/postgres?sslmode=disable" \
  pnpm --filter @honome/server exec node --test test/postgres/restore-drill.test.ts
