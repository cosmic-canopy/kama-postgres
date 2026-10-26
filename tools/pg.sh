#!/bin/sh
# pg.sh — the PostgreSQL server the integration tests run against, in a container (on Windows, natively: see
# tools/pg-native.sh).
#
#   tools/pg.sh up      [--version N]   start (or reuse) postgres:N and a hot standby of it, wait until both accept logins
#   tools/pg.sh down    [--version N]   remove the container
#   tools/pg.sh stop    [--version N]   stop the server (a fast shutdown); its data stays in the container
#   tools/pg.sh start   [--version N]   start a stopped server again, and wait until it accepts logins
#   tools/pg.sh restart [--version N]   stop and start it: what a session sees when the server restarts
#   tools/pg.sh env     [--version N]   print the PGTEST_* settings (also written to out/pgtest-N.env)
#   tools/pg.sh psql    [--version N] [psql args…]   psql inside the container, as the superuser
#   tools/pg.sh logs    [--version N]   the server log
#   tools/pg.sh smoke   [--version N]   log in once per auth method with the container's own psql
#
# N defaults to 18. Supported: 14 15 16 17 18, plus 19 while it is in beta. Each version gets its own
# container (kama-pg-N) and host port (543N, bound to 127.0.0.1 only), so versions can run side by side.
#
# The runtime is $CONTAINER_RUNTIME, else podman, else docker. The image is the official
# docker.io/library/postgres:N — for 19, the newest beta tag until GA (`19beta4`); PGTEST_IMAGE overrides. The server is configured from tests/integration/server/ (pg_hba.conf with one
# role per auth method, TLS on) and the throwaway PKI from tools/gen-test-certs.sh.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cmd=${1:-}
[ -n "$cmd" ] && shift
VERSION=18
if [ "${1:-}" = "--version" ]; then VERSION=${2:?--version needs a value}; shift 2; fi

case "$VERSION" in
    14|15|16|17|18|19) ;;
    *) echo "pg.sh: unsupported version '$VERSION' (14–19)" >&2; exit 2 ;;
esac

NAME="kama-pg-$VERSION"
PORT="543$VERSION"
# A hot standby streams from each server (target_session_attrs, load_balance_hosts): its own container on a network
# the two share, where the primary is "primary", and its own port.
STANDBY="$NAME-standby"
STANDBY_PORT="544$VERSION"
NET="kama-pg-net-$VERSION"
TAG=$VERSION
[ "$VERSION" = 19 ] && TAG=19beta4   # no bare `19` tag until GA; move this when 19.0 ships
IMAGE=${PGTEST_IMAGE:-docker.io/library/postgres:$TAG}
ENVFILE="$ROOT/out/pgtest-$VERSION.env"
SUPERPW=kp_super_pw
# kp_saslprep's password, as UTF-8 in octal: U+FF2B U+FF30, U+00AD, "sasl", U+00A0, "prep", U+FB01.
SASLPREP_PW=$(printf '\357\274\253\357\274\260\302\255sasl\302\240prep\357\254\201')

running() { [ "$("$RT" inspect -f '{{.State.Running}}' "$NAME" 2>/dev/null || true)" = "true" ]; }
exists() { "$RT" inspect "$NAME" >/dev/null 2>&1; }
standbyRunning() { [ "$("$RT" inspect -f '{{.State.Running}}' "$STANDBY" 2>/dev/null || true)" = "true" ]; }
onNetwork() { "$RT" inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$NAME" 2>/dev/null | grep -q "$NET"; }

write_env() {
    mkdir -p "$ROOT/out"
    cat > "$ENVFILE" <<EOF
PGTEST_VERSION=$VERSION
PGTEST_HOST=127.0.0.1
PGTEST_PORT=$PORT
PGTEST_STANDBY_PORT=$STANDBY_PORT
PGTEST_DATABASE=kp_test
PGTEST_CERTDIR=$ROOT/out/test-certs
PGTEST_SUPERUSER=postgres
PGTEST_SUPERUSER_PASSWORD=$SUPERPW
PGTEST_SCRAM_PASSWORD=kp_scram_pw
PGTEST_PASSWORD_PASSWORD=kp_password_pw
PGTEST_MD5_PASSWORD=kp_md5_pw
PGTEST_MD5_SCRAM_PASSWORD=kp_md5_scram_pw
PGTEST_SSL_ONLY_PASSWORD=kp_ssl_only_pw
PGTEST_NOSSL_PASSWORD=kp_nossl_pw
PGTEST_CLIENT_KEY_PASSWORD=kp_client_key_pw
PGTEST_SASLPREP_PASSWORD='$SASLPREP_PW'
EOF
}

# On Windows there is no container runtime: the server is EDB's binaries, run natively (tools/pg-native.sh), with the
# same ports, roles, configuration and environment file. PGTEST_NATIVE=1 or 0 overrides the choice.
NATIVE=${PGTEST_NATIVE:-}
if [ -z "$NATIVE" ]; then
    case "$(uname -s)" in MINGW*|MSYS*) NATIVE=1 ;; *) NATIVE=0 ;; esac
fi
if [ "$NATIVE" = 1 ]; then . "$ROOT/tools/pg-native.sh"; exit 0; fi

if [ -n "${CONTAINER_RUNTIME:-}" ]; then RT=$CONTAINER_RUNTIME
elif command -v podman >/dev/null 2>&1; then RT=podman
elif command -v docker >/dev/null 2>&1; then RT=docker
else echo "pg.sh: neither podman nor docker found (set CONTAINER_RUNTIME)" >&2; exit 1
fi

# Ready means the FINAL server answers over TCP. The image's entrypoint first runs a temporary server
# listening on the Unix socket only, so a socket-only probe would pass during initialisation.
wait_ready() {
    i=0
    while [ $i -lt 120 ]; do
        if "$RT" exec "$NAME" pg_isready -q -h 127.0.0.1 -p 5432 -U postgres 2>/dev/null; then return 0; fi
        running || { echo "pg.sh: $NAME exited during startup:" >&2; "$RT" logs "$NAME" 2>&1 | tail -30 >&2; exit 1; }
        sleep 1; i=$((i + 1))
    done
    echo "pg.sh: $NAME not ready after 120 s" >&2; "$RT" logs "$NAME" 2>&1 | tail -30 >&2; exit 1
}

# The standby: a base backup of the primary (pg_basebackup -R, so it starts in recovery and streams from it), then
# the server. Ready means it answers and is in recovery.
startStandby() {
    "$RT" rm -f "$STANDBY" >/dev/null 2>&1 || true
    "$RT" run -d --name "$STANDBY" --network "$NET" --network-alias standby \
        -p "127.0.0.1:$STANDBY_PORT:5432" \
        -e PGPASSWORD=kp_repl_pw \
        --entrypoint bash \
        "$IMAGE" -c 'set -e
            mkdir -p "$PGDATA" && chown postgres:postgres "$PGDATA" && chmod 0700 "$PGDATA"
            if [ ! -s "$PGDATA/PG_VERSION" ]; then
                until gosu postgres pg_basebackup -h primary -p 5432 -U kp_repl -D "$PGDATA" -R -X stream -c fast; do sleep 1; done
            fi
            exec gosu postgres postgres -D "$PGDATA"' >/dev/null
    i=0
    while [ $i -lt 120 ]; do
        if [ "$("$RT" exec "$STANDBY" psql -X -A -t -q -h 127.0.0.1 -U kp_trust -d kp_test -c 'select pg_is_in_recovery()' 2>/dev/null || true)" = "t" ]; then return 0; fi
        standbyRunning || { echo "pg.sh: $STANDBY exited during startup:" >&2; "$RT" logs "$STANDBY" 2>&1 | tail -30 >&2; exit 1; }
        sleep 1; i=$((i + 1))
    done
    echo "pg.sh: $STANDBY not ready after 120 s" >&2; "$RT" logs "$STANDBY" 2>&1 | tail -30 >&2; exit 1
}

case "$cmd" in
    up)
        "$ROOT/tools/gen-test-certs.sh"
        # A server stopped by `stop` is started again, with its data, rather than made anew.
        if exists && ! running; then
            "$RT" start "$NAME" >/dev/null
            wait_ready
            echo "pg.sh: $NAME started again on 127.0.0.1:$PORT"
        fi
        # A server keeps the certificates it was created with (they are copied into PGDATA once). After a new PKI,
        # it would serve a certificate from a CA the tests no longer have: recreate it.
        if running && ! "$RT" exec "$NAME" sh -c 'cmp -s /certs/ca.crt "$PGDATA/ca.crt"' 2>/dev/null; then
            echo "pg.sh: $NAME has an older test PKI; recreating it"
            "$RT" rm -f "$NAME" "$STANDBY" >/dev/null 2>&1 || true
        fi
        "$RT" network inspect "$NET" >/dev/null 2>&1 || "$RT" network create "$NET" >/dev/null
        # A server from before the standby (no shared network, no replication role) is made again.
        if running && ! onNetwork; then
            echo "pg.sh: $NAME predates its standby; recreating it"
            "$RT" rm -f "$NAME" "$STANDBY" >/dev/null 2>&1 || true
        fi
        # A server from before the kp_style database (10-roles.sql) is made again.
        if running && ! "$RT" exec "$NAME" psql -X -A -t -q -U postgres -d postgres -c "select datname from pg_database where datname = 'kp_style'" 2>/dev/null | grep -q kp_style; then
            echo "pg.sh: $NAME predates the kp_style database; recreating it"
            "$RT" rm -f "$NAME" "$STANDBY" >/dev/null 2>&1 || true
        fi
        if running; then
            echo "pg.sh: $NAME already running on 127.0.0.1:$PORT"
        else
            "$RT" rm -f "$NAME" >/dev/null 2>&1 || true
            "$RT" rm -f "$STANDBY" >/dev/null 2>&1 || true
            "$RT" run -d --name "$NAME" --network "$NET" --network-alias primary \
                -e POSTGRES_PASSWORD="$SUPERPW" \
                -p "127.0.0.1:$PORT:5432" \
                -v "$ROOT/out/test-certs:/certs:ro" \
                -v "$ROOT/tests/integration/server:/kp:ro" \
                -v "$ROOT/tests/integration/server/initdb:/docker-entrypoint-initdb.d:ro" \
                "$IMAGE" >/dev/null
            wait_ready
            echo "pg.sh: $NAME ready on 127.0.0.1:$PORT ($("$RT" exec "$NAME" postgres --version))"
        fi
        if standbyRunning; then
            echo "pg.sh: $STANDBY already running on 127.0.0.1:$STANDBY_PORT"
        else
            startStandby
            echo "pg.sh: $STANDBY ready on 127.0.0.1:$STANDBY_PORT, streaming from $NAME"
        fi
        write_env
        ;;
    down)
        "$RT" rm -f "$STANDBY" "$NAME" >/dev/null 2>&1 || true
        "$RT" network rm "$NET" >/dev/null 2>&1 || true
        rm -f "$ENVFILE"
        echo "pg.sh: $NAME removed"
        ;;
    stop)
        # The image stops postgres with SIGINT, a fast shutdown: each session is ended with FATAL 57P01, then the
        # server exits. PGDATA is the container's own volume, so the data and configuration are kept.
        exists || { echo "pg.sh: $NAME does not exist (tools/pg.sh up --version $VERSION)" >&2; exit 1; }
        "$RT" stop -t 30 "$NAME" >/dev/null
        echo "pg.sh: $NAME stopped"
        ;;
    start)
        exists || { echo "pg.sh: $NAME does not exist (tools/pg.sh up --version $VERSION)" >&2; exit 1; }
        running || "$RT" start "$NAME" >/dev/null
        wait_ready
        echo "pg.sh: $NAME ready on 127.0.0.1:$PORT"
        ;;
    restart)
        exists || { echo "pg.sh: $NAME does not exist (tools/pg.sh up --version $VERSION)" >&2; exit 1; }
        "$RT" restart -t 30 "$NAME" >/dev/null
        wait_ready
        echo "pg.sh: $NAME restarted on 127.0.0.1:$PORT"
        ;;
    env)
        write_env
        cat "$ENVFILE"
        ;;
    psql)
        exec "$RT" exec -i "$NAME" psql -v ON_ERROR_STOP=1 -U postgres -d kp_test "$@"
        ;;
    logs)
        exec "$RT" logs "$NAME"
        ;;
    smoke)
        # One login per method, from inside the container over TCP, so this checks the SERVER's
        # configuration independently of the kama client. libpq wants a client key it alone can read,
        # hence the private copy.
        "$RT" exec -i -e SASLPREP_PW="$SASLPREP_PW" "$NAME" sh -eu -s <<'EOF'
cp /certs/client.key /tmp/client.key && chmod 0600 /tmp/client.key
try() {  # try <expect ok|fail> <what> <conninfo> [password]
    if PGPASSWORD="${4:-}" psql -X -A -t -q -d "$3" -c "select 1" >/dev/null 2>/tmp/err; then got=ok; else got=fail; fi
    if [ "$got" = "$1" ]; then echo "  ok    $2"; else echo "  WRONG $2 (expected $1, got $got): $(cat /tmp/err)"; exit 1; fi
}
B="host=127.0.0.1 dbname=kp_test"
try ok   "trust"                         "$B user=kp_trust sslmode=disable"
try ok   "password (cleartext)"          "$B user=kp_password sslmode=disable" kp_password_pw
try ok   "md5"                           "$B user=kp_md5 sslmode=disable" kp_md5_pw
try ok   "md5 method, SCRAM password"    "$B user=kp_md5_scram sslmode=disable require_auth=scram-sha-256" kp_md5_scram_pw
try ok   "scram-sha-256"                 "$B user=kp_scram sslmode=disable" kp_scram_pw
try ok   "scram-sha-256, SASLprep"       "$B user=kp_saslprep sslmode=disable" "$SASLPREP_PW"
try ok   "scram-sha-256-plus (TLS)"      "$B user=kp_scram sslmode=require channel_binding=require" kp_scram_pw
try ok   "verify-full vs test CA"        "host=localhost dbname=kp_test user=kp_scram sslmode=verify-full sslrootcert=/certs/ca.crt" kp_scram_pw
try fail "verify-full vs untrusted CA"   "host=localhost dbname=kp_test user=kp_scram sslmode=verify-full sslrootcert=/certs/other-ca.crt" kp_scram_pw
try ok   "client certificate"            "$B user=kp_cert sslmode=require sslcert=/certs/client.crt sslkey=/tmp/client.key"
try ok   "ssl-only role over TLS"        "$B user=kp_ssl_only sslmode=require" kp_ssl_only_pw
try fail "ssl-only role without TLS"     "$B user=kp_ssl_only sslmode=disable" kp_ssl_only_pw
try ok   "nossl role without TLS"        "$B user=kp_nossl sslmode=disable" kp_nossl_pw
try fail "nossl role over TLS"           "$B user=kp_nossl sslmode=require" kp_nossl_pw
try fail "wrong password"                "$B user=kp_scram sslmode=disable" wrong
try ok   "client certificate required"   "$B user=kp_cert sslmode=require sslcertmode=require sslcert=/certs/client.crt sslkey=/tmp/client.key"
try fail "client certificate not sent"   "$B user=kp_scram sslmode=require sslcertmode=require" kp_scram_pw
try ok   "the standby, in recovery"      "host=standby dbname=kp_test user=kp_trust sslmode=disable"
[ "$(psql -X -A -t -q -d "host=standby dbname=kp_test user=kp_trust sslmode=disable" -c "select pg_is_in_recovery()")" = "t" ] \
    && echo "  ok    the standby is in hot standby" || { echo "  WRONG the standby is not in recovery"; exit 1; }
if [ "$(psql -X -A -t -q -d "$B user=kp_trust sslmode=disable" -c "show server_version_num")" -ge 170000 ]; then
    try ok "direct TLS negotiation"      "$B user=kp_scram sslmode=require sslnegotiation=direct" kp_scram_pw
fi
EOF
        echo "pg.sh: smoke OK against $NAME"
        ;;
    *)
        sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
        exit 2
        ;;
esac
