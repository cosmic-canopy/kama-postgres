# Survey, 2026-10-24: this repository at 0.4.0 (fb42423): what it does not do, and what it does without documenting it

> An agent's read-only review for the parity triage (docs/ROADMAP.md, "Parity with the peers"). Nothing was built or
> run, so a cost or behaviour marked *(code reading)* is inferred from the source, not measured or tested. Paths are
> relative to this repository at fb42423.

# @kama/postgres 0.4.0: audit of what it doesn't do, and what it does without documenting it

I only read the code: nothing was built, run or edited. "README" and "CL" mean README.md and CHANGELOG.md. A finding marked *(code reading)* follows from the source and is not covered by any test I found.

## 1. Refusals in src/

**Config validation in libpq's own words.** CL 0.1.0 (line 473) covers these as a group ("every setting checked with libpq's messages"):
- require_auth: config.kama:305, 310, 331.
- Service not found: config.kama:717, 731. Nested service: service.kama:74.
- Invalid values for channel_binding, sslmode, sslnegotiation, sslcertmode, gssencmode, target_session_attrs, load_balance_hosts: config.kama:795, 805, 808, 828, 836, 850, 858.
- Weak sslmode with direct negotiation or with sslrootcert=system: config.kama:814, 818.
- TLS version range: config.kama:822–824. Protocol range: config.kama:1018, 1023, 1030.
- Host/hostaddr/port counts: config.kama:938, 947. Integer values: config.kama:1079. SCRAM keys: config.kama:1245, 1249.
- Connection-string syntax: conninfo.kama:145–392.

**Features refused**
- `gssencmode=require` → "gssencmode value "require" invalid when GSSAPI support is not compiled in" (config.kama:838–840). README never mentions gssencmode. **UNDOCUMENTED**.
- `replication=<any non-empty value>` → "replication connections are not supported by this client" (config.kama:863–865). This includes `replication=false` or `0`, which libpq treats as an ordinary session. In CL:477 only. **UNDOCUMENTED in README**.
- `client_encoding` other than UTF8/auto → "…is not supported: this client speaks UTF8 only" (config.kama:1095–1096). **UNDOCUMENTED**.
- Server's `client_encoding` not UTF8 at startup → protocol violation, the session ends (connection.kama:2456–2462). **UNDOCUMENTED**.
- OAUTHBEARER → "the server requested OAuth authentication (OAUTHBEARER), which this client does not support" (connection.kama:2499–2501). README:508 names only GSSAPI, Kerberos and SSPI. **UNDOCUMENTED**.
- Kerberos 4/5, crypt, GSSAPI, SSPI (falls to "authentication method 9 not supported"), unknown methods (connection.kama:2868–2874). Documented at README:20 and 508.
- `requirepeer` on a transport a Dialer opened → "requirepeer cannot be checked on a transport a Dialer opened" (session/route.kama:46). **UNDOCUMENTED**.
- `requirepeer` on Windows (route.kama:64): documented, README:519.
- OpenSSL engine key (secure/setup.kama:224): documented, README:157. TLS max below 1.2: documented, README:152–153.
- AuthenticationOk before the SCRAM proof (connection.kama:2360): CL:485 only.

**Usage refusals (connection stays usable)**
- NUL byte in query text, password, name, setting or CopyFail reason: connection.kama:542, 1449, 1546, 1852, 1932, 1936, 2334, 2370, 2381, 2523, 2778. **UNDOCUMENTED**.
- COPY through `simpleQuery`/`query`: connection.kama:629, 2077. In CL:300 only.
- "the statement did not start a COPY FROM STDIN/TO STDOUT": connection.kama:1601–1604. **UNDOCUMENTED**.
- A portal outside a transaction block: connection.kama:751. Hinted at README:112–113.
- `nextRows` and `fetch` argument checks: connection.kama:727–728, 769.
- `began()` already claimed, or superseded by a later mint: connection.kama:865–867. "The transaction is over": transaction.kama:122. Partly documented.
- `resetSession` when the server sent no `server_version`: connection.kama:957. **UNDOCUMENTED**.
- libpq's busy and pipeline refusals: connection.kama:1003, 1012, 1026, 1103, 1770–1771, 1791. Documented in CL:327–329.
- This client's own pipeline-usage refusals: connection.kama:1113, 1123, 1187.
- Cancel refusals: connection.kama:1704–1723. "connectOver has no address" is documented at README:290.

**Session-ending events**
- `ping()` got a result back: connection.kama:931.
- Still in a block after a reset: connection.kama:982.
- Non-UTF-8 text in a row: connection.kama:579–581, 2014–2016. A mid-session `SET client_encoding` is never checked, so a non-UTF-8 encoding ends the session at the first non-ASCII value. *(code reading)* **UNDOCUMENTED**.

**Type refusals**
- Multi-dimensional arrays: array.kama:71 (binary) and 133/152 (text); decode.kama:376; query.kama:99–100. README never says arrays are 1-D; CL:437 does.
- A binary 2-D array cannot be read even as a string (tests/unit/src/typed_test.kama:135–136). **UNDOCUMENTED**.
- A struct as a parameter: "a struct is not a parameter value" (query.kama:91). **UNDOCUMENTED**.
- A nested struct or composite in `rowAs`, or a struct from a column: decode.kama:336–337. **UNDOCUMENTED**.
- `int8` and `uint16` kama targets always mismatch (decode.kama:399, 418). Only the widening rules exist (decode.kama:29–31, CL:429), and README never states them.
- A NULL array element into a plain `DynamicArray<T>`: decode.kama:534.
- Duplicate column names in `rowAs`: decode.kama:566. In CL:431 only.
- date/timestamp ±infinity, and timestamptz outside 1677–2262, are OutOfRange: datetime.kama:13–14, 153, 158, 221, 226, 261–268. **UNDOCUMENTED in README**.
- jsonb with a version other than 1: codec.kama:191. Malformed numeric: numeric.kama:276–282.

**Pool refusals**
- Options validation (maxSize < 1, minIdle, negative durations, idleTimeout < healthCheck): pool.kama:105–125. **UNDOCUMENTED**.
- `share()` on a joined pool: pool.kama:710. Partly documented at README:358.
- Joining a PoolShare twice **panics**: pool.kama:640. **UNDOCUMENTED**.

## 2. Connection keywords (keywords.kama:25–74)

| keyword | status |
|---|---|
| service, user, password, passfile, dbname, host, hostaddr, port | Honoured (config.kama:685–1006) |
| channel_binding, require_auth, scram_client_key/scram_server_key | Honoured (786–795, 1008–1012) |
| connect_timeout | Honoured, per address; negative becomes 0 (1037–1040) |
| options, application_name, fallback_application_name | Honoured, sent at startup (1090–1093) |
| client_encoding | Only UTF8/auto; anything else refused (1094–1098) |
| keepalives, keepalives_idle, keepalives_interval | Honoured (route.kama:110–127) |
| keepalives_count | Honoured; not read on Windows, as libpq (config.kama:1160–1161) |
| tcp_user_timeout | Honoured; on Windows parsed and **no effect** (README:520); 0 leaves it unset (route.kama:128–129) |
| sslmode, sslnegotiation, sslcert, sslkey, sslcertmode, sslpassword, sslrootcert, sslcrl, sslcrldir, sslsni, ssl_min/max_protocol_version, sslkeylogfile | Honoured (876–918). Minimum TLSv1/1.1 silently becomes 1.2 (README:152). SSL_CERT_DIR not read (README:156) |
| requirepeer | Honoured; refused on Windows and over a Dialer |
| min_/max_protocol_version, target_session_attrs, load_balance_hosts | Honoured |
| replication | Refused if non-empty |
| gssencmode | disable/prefer accepted and do nothing (default "disable"); require refused |
| **sslcompression** | **Accepted, ignored**: never read; `sslAttribute("compression")` is always "off" (connection.kama:2570) |
| **krbsrvname, gsslib, gssdelegation** | **Accepted, ignored**: never read (same as libpq without GSSAPI) |
| **oauth_issuer, oauth_client_id, oauth_client_secret, oauth_scope** | **Accepted, ignored**; OAUTHBEARER refused at auth time |

Other cases:
- Environment: PGREQUIRESSL, PGSERVICEFILE, PGSYSCONFDIR, PGDATESTYLE, PGTZ and PGGEQO are honoured (config.kama:758, 692, 708, 1099–1108).
- **There is no compiled-in sysconfdir** (config.kama:707). A distro-wide pg_service.conf is found only through PGSYSCONFDIR. **UNDOCUMENTED**.
- **The default socket directory is /tmp** (pgpass.kama:14), not Debian/Ubuntu's /var/run/postgresql. **UNDOCUMENTED**.
- **`ConnInfo.set(keyword:, value:)` accepts any keyword** (conninfo.kama:28–38). `Config.resolve` reads only the known ones (config.kama:530–536), so a misspelled keyword set from code is **silently dropped**. The string parser does refuse it. *(code reading)*
- Possible divergence to check: libpq raises `connect_timeout=1` to 2 s; this client uses 1 s as given.

The "never silently ignored" rule is stated in src/postgres.kama:21–22, config.kama:22 and ROADMAP:690. The ignored rows in the table and the dropped `ConnInfo` keyword contradict it.

## 3. Types

- **Binary read** (decode.kama:52–57): bool, int2, int4, int8, oid, float4, float8, text, varchar, bpchar, name, json, jsonb (v1), bytea, uuid, date, time, timetz, timestamp, timestamptz, interval, numeric, and 1-D arrays of each.
- **Text read:** every type reads as a string (its server text).
  - Arrays of text-only built-ins (inet[], int4range[], box[] with ';') read into `DynamicArray<string>`.
  - A type with no codec is asked for in text (`hasBinaryCodec`), so it reads as a string. The "no codec for a binary value" branch (decode.kama:183) is effectively unreachable.
- **Binary parameters:** int2, int4, int8 and oid (from integers that fit), float4/float8, bool, bytea (query.kama:318–350).
  - Everything else goes as text for the server's input function: uuid, timestamps, numeric, arrays, enums (by variant name), strings.
  - In a pipeline, SQL the cache hasn't described sends every value as text and reads text columns (README:479–480).
- **Mapping:**
  - timestamp → `LocalDateTime` (not std Timestamp); timestamptz → std `Timestamp`; date → std `Date`.
  - time/timetz/interval/numeric → `postgres::types` (TimeOfDay, TimeTz, Interval, Numeric). README never names these types.
  - numeric does not read into int64 or float64: use Numeric (`toInt64`/`toFloat64`) or string.
- **Text-only, readable as string:**
  - inet/cidr, ranges, multiranges, money, macaddr/macaddr8, bit/varbit, xml, tsvector/tsquery, geometric types, pg_lsn, reg*.
  - Composite/record: string only, no struct mapping.
  - Domains are transparent: RowDescription carries the base type.
  - Enums read into payload-less kama enums by label. But enum[], domain[] and composite[] have OIDs this client doesn't know, so they read only as one string, never as `DynamicArray<E>`.
  - Extension types (hstore, pgvector, PostGIS) work as text: string in, string out. No OID lookup by name; oids.kama:8–9 says it must be done, and it isn't.
- **json/jsonb into std `JsonValue`** yields a JSON *string* holding the document, not a parsed object: the cell is Text and `peekKind` says String (decode.kama:155–159, 487). *(code reading; no test covers a json column)*
- **Arrays:**
  - Lower bounds are dropped; parameters always start at 1.
  - NULL elements into plain `DynamicArray<T>` are refused; `DynamicArray<Optional<T>>` is untested.
  - n-D arrays are refused, and in binary are unreadable even as a string.
- **Format-dependent text** *(code reading)*:
  - A binary timestamptz read as a string is UTC "…+00" (datetime.kama:280–287). The same column from `simpleQuery` is in the session's TimeZone. decode.kama:36 claims "as psql shows it".
  - datetime.kama:18 says DateStyle ISO and IntervalStyle postgres are "the defaults this client sets", but `buildStartup` sets neither (config.kama:1085–1110). Text-format date and interval reads therefore depend on the server's settings or PGDATESTYLE.
- **No codec registry.**
  - `hasBinaryCodec` and `scalarCodec` are fixed lists.
  - The only extension point is a type you own implementing `Deserializable` (reading `readString`) and `PgParam` (query.kama:37–39). That gives text-only codecs.
  - std's `JsonValue` can't be a parameter (no retroactive conformance); pass a string.

## 4. Public API vs README

**Exported but not in README** (most appear only in CL, some nowhere):
- Connection:
  - `closeStatement`, `discardRows`, `isStreaming`, `closePortal`, `pipelineStatus`, `queryTimeout()`;
  - `serverVersion`, `parameter(name:)`, `transactionStatus`, `processId`, `protocolVersion`;
  - **`setNoticeHandler`/`clearNoticeHandler`**: README mentions NoticeHandler but never how to set one;
  - `takeNotifications`, `sslAttributeNames`.
- `CancelToken.cancelWith(dialer:)` and `processId`.
- Rows: `columnIndex`, `columnCount`, `bytes`, `byteSize`, `isNull`, `commandTag`, `rowsAffected`, `suspended`. `Portal.isFinished`. Statement: `parameterCount`, `parameterType`, `field`. `Query.make`/`add`/`addNull`/`Query.of(statement:)` (README shows only the `pg` tag). CopyInfo accessors.
- `Limits.unbounded()`. `Config.resolve(info:, environment:)`, `Environment`, `ConnInfo`.
- PgError's 17 variants, `ServerError` field accessors, `ConnectError`/`ConnectAttempt`.
- `PoolOptions.queryTimeout`/`queryGrace`; the `Connector` contract (`open`, `fork`).
- Whole public modules: `postgres::protocol` (frame/decode/MessageWriter/ScramClient/saslPrep), `postgres::conninfo`, `postgres::types`, and `postgres::sqlstate` helpers (`sqlstateText`, `conditionName`), plus `verifyServerName`.

**README claims the code does not back**
- README:500–501, "inet/cidr … and ranges": there is no inet, cidr or range codec; they are text strings like any type. postgres.kama:10 also names an `Inet` type that doesn't exist.
- README:111, a column into `JsonValue`: true, but json/jsonb come back as strings (§3).
- README:11–13, tested on macOS arm64 against 14–18 and 19 beta: CI has only a macOS *unit* job (ci.yml:4–7, "macOS runners have no container runtime"). macOS integration runs only on the maintainer's machine.
- decode.kama:36 "as psql shows it" vs UTC timestamptz text; datetime.kama:18 "defaults this client sets" (both §3).
- Internal docs are stale: AGENTS.postgres.md says kama ≥ 0.9.690 and `@kama/tls` ^0.1.3, while kama.json says ≥ 0.9.734 and ^0.1.7.

## 5. Protocol features not implemented

- **Kerberos:** GSSAPI/SSPI auth and gssencmode. ROADMAP phase 10, "design first" (ROADMAP:70). `gssEncRequest` exists in protocol/frontend.kama but is never used.
- **OAUTHBEARER** (libpq 18).
- **Replication connections.** `CopyBothResponse` is decoded (backend.kama:169) and treated as a protocol violation.
- **Fastpath FunctionCall/FunctionCallResponse:** absent from both directions. So there is no client-side large-object API (lo_import/lo_export/lo_read); only SQL functions such as `lo_get`/`lo_put`.
- **Pipelines:**
  - No named statements or portals (README:481);
  - no PQsendDescribePrepared/Portal, PQsendClosePortal, or simple-query sends;
  - unknown SQL goes untyped, as text.
- **No asynchronous API:** no PQsocket, PQconsumeInput, PQisBusy or non-blocking connect. Every call blocks its isolate; `waitForNotification` waits on one connection only.
- **No SQL escaping helpers** (PQescapeLiteral/PQescapeIdentifier). That matters for dynamic `LISTEN` channels and identifiers.
- **No COPY row encoder** (pgx's CopyFrom from rows): only raw bytes or a Reader.
- **No PQping-style probe** without authenticating.
- **No `_pq_` protocol extensions** requested (connection.kama:2588).
- **A statement missing on the server (26000) is never evicted from the cache.** Only 0A000 is (connection.kama:2074). A transaction-mode pooler or a single `DEALLOCATE` then makes that SQL fail on the connection until it closes. *(code reading)*
- n-D arrays, composite/record codecs, ranges, inet.
- No TODO/FIXME/XXX markers in src/.

## 6. Pool features absent (pool.kama:647–763)

The API is `make`, `makeWith`, `join`, `share`, `acquire`, `Lease.conn()`, and `PoolOptions` (11 fields). Missing:
- **Hooks:** none. `Connector.open` is the only after-connect seam. No before-acquire, after-release or before-close hook, and no custom validation query.
- **Statistics:** none. std's channel has no length (ROADMAP:581).
- **Graceful close or drain:** none. There is no `close()`; drop only. A lease that outlives its pool closes its connection.
- **Acquire controls:**
  - No `tryAcquire` and no per-call timeout (deliberate, ROADMAP:404).
  - **acquireTimeout does not bound acquire's own connect.** Only connect_timeout does (pool.kama:65–66).
  - No limit on waiters.
- **Warm-up:** minIdle connects in the background only. `make` never connects, and minIdle failures are only logged (pool.kama:533).
- **Moving leases:** Lease and Pool aren't Sendable. Joining a PoolShare twice panics.
- **Detaching a connection** from the pool, and LIFO order: neither exists.

## 7. Observability

- No tracing hook, no metrics, no query timing, no PQtrace.
- tests/unit/src/trace.kama, the fe-trace port, is test-only; nothing like it is in src/.
- Output is std::log under the tag `postgres`:
  - notices (notice.kama:15–23);
  - warnings for the password file, a dropped notification, a window that couldn't roll back, keylog failures, and minIdle connect failures.
- Wire tracing is possible only through your own `Transport` via `connectOver`, or a `Dialer`.
  - TLS wraps the dialer's transport, so a tracer sees ciphertext under TLS.
  - A Dialer's sockets silently get no keepalives or tcp_user_timeout (transport.kama:42–44).
- `postgres::protocol::frame`/`decode` are public for anyone building their own tracer.

## 8. Platforms and targets

- **CI unit tests** (debug and release): linux-x64, macos-arm64 (macos-14), windows-x64 (ci.yml:44–46).
- **CI integration:**
  - Linux x64 under docker, PostgreSQL 14–19; 19 may fail without failing the run (ci.yml:95, 101).
  - Windows, PostgreSQL 18 native (EDB zip).
- **Not tested anywhere:** Linux aarch64, macOS x86_64, Windows arm64, the BSDs, musl/Alpine, 32-bit, wasm (no wasm leg).
  - On the BSDs, `socketPathMax` uses Linux's 107 (transport.kama:252–253); BSD's sun_path is 104.
  - Abstract sockets are Linux-only (transport.kama:238–249).
- **Servers not tested:** PostgreSQL < 14 (although reset gates go back to 8.x), Windows servers other than 18, poolers (PgBouncer), and compatible databases.

## 9. Documentation gaps

- **Isolates and threads:** Connection is Sendable, blocking, one isolate at a time. Rows, PgError and CancelToken are Sendable; Pool and Lease are not. README states only the pool's rules.
- **Why nearly every API is `unsafe fn`**, so examples' helpers are `unsafe fn`. Never explained.
- **Type mapping:** column → kama table, widening rules, LocalDateTime vs Timestamp, infinity, 1-D arrays, NULL elements, text vs binary differences, which parameters go binary, structs refused.
- **Error handling:** the PgError variants and which leave the session usable (Usage, Value, Server, Limit for resultBytes) versus closed (Lost, Protocol, Closed, Timeout after the grace period). The `isClosed()` pattern, `ConnectError` attempts, `sqlstate` constants. The doc comment on `PgError::Timeout` mentions only connect_timeout.
- **Notices:** how to set a NoticeHandler; KAMA_LOG/setLogSink (notice.kama:17).
- **Configuring without the process environment** (`Config.resolve` + `Environment.empty()`), and `ConnInfo`'s unchecked keywords.
- **Implementing Transport, Dialer and Connector:** non-blocking/WouldBlock semantics, `wait`, `explain`, `postgres::Ready`, `fork()`.
- **PgBouncer/poolers:** when to use `CacheMode::Describe`; the sc*/s*/p*/sp_* names this client takes.
- **Unix defaults:** /tmp socket and no sysconfdir.
- **Statement lifecycle:** a Statement is tied to its connection, and an unclosed one keeps reset on the long form.
- **acquireTimeout vs connect_timeout** in the pool.
- **Upgrade notes** live only in CHANGELOG, which README never links. docs/ is excluded from publish (kama.json), so there's no shipped API reference.

## Top undocumented or surprising items

1. README claims inet/cidr and range support; there are no codecs, only text (README:500, postgres.kama:10).
2. json/jsonb into `JsonValue` gives a JSON string, not a parsed object *(code reading)*.
3. A binary 2-D array can't be read at all, not even as a string (typed_test.kama:135).
4. A mid-session `SET client_encoding` to non-UTF8 ends the session at the first non-ASCII value *(code reading)*. Non-UTF8 `client_encoding` is also refused at config time, undocumented.
5. A cached statement missing server-side (26000) is never evicted *(code reading)*.
6. `ConnInfo.set` silently drops unknown keywords.
7. sslcompression, krbsrvname, gsslib, gssdelegation and oauth_* are accepted and never read, contradicting the "never ignored" rule.
8. Default socket directory is /tmp, and there's no system sysconfdir. Debian/Ubuntu users will miss /var/run/postgresql and /etc/postgresql-common.
9. OAUTHBEARER and `replication` (even `replication=false`) are refused, and README never says so.
10. Binary timestamptz read as a string is UTC; the comment claims DateStyle/IntervalStyle are set, and they aren't.
11. date/timestamp infinity and timestamptz outside 1677–2262 fail to read (OutOfRange); undocumented.
12. Enum, domain and composite arrays read only as one string; structs can't be parameters.
13. No way to register a codec, and no lookup of extension OIDs.
14. Joining a PoolShare twice panics; invalid pool options are refused, both undocumented.
15. acquireTimeout doesn't bound acquire's connect; minIdle failures are only logged.
16. No pool stats, hooks or drain, and no tracing or metrics at all.
17. A Dialer's sockets get no keepalives or tcp_user_timeout, and `requirepeer` over a Dialer is refused; neither is in README.
18. `setNoticeHandler`, `Config.resolve`/`Environment`, `Query.make`/`add` and the `postgres::types` value types are absent from README.
19. No macOS integration job in CI despite README's tested-on claim; Linux arm64, BSD and wasm are untested.
20. AGENTS.postgres.md's floors are stale (0.9.690 and ^0.1.3 vs 0.9.734 and ^0.1.7).
