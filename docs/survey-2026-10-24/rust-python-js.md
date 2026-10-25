# Survey, 2026-10-24: tokio-postgres 0.7.18, sqlx 0.9.0, asyncpg 0.32.0, psycopg 3.3.6 with psycopg_pool 3.3.3, and postgres.js 3.4.9, plus the MagicStack/pgbench and porsager/postgres-benchmarks harnesses

> An agent's read-only survey for the parity triage (docs/ROADMAP.md, "Parity with the peers"). Each peer was read
> at the tag named, from a shallow clone with grep and sed; nothing was built or run. Paths are relative to the
> peer's repository at that tag. The clones were in a session scratchpad and are gone: clone the tag again to check
> a claim. "Not found" means searched for and not seen, not proven absent.

**How this was done.** Each repo is shallow-cloned at its release tag under `/private/tmp/claude-501/-Users-matt-Documents-kama-postgres/9994f9da-ade0-4d53-827e-21d80ca45c09/scratchpad/peers/`:
- the five drivers: `rust-postgres`, `sqlx`, `asyncpg`, `psycopg`, `psycopg-pool`, `postgresjs`;
- `py-pgproto`, asyncpg's codec submodule, at its pinned commit;
- the two benchmark harnesses: `pgbench` (MagicStack) and `postgres-benchmarks` (porsager);
- the asyncpg 2023 benchmark gist, saved as `../peers-data/asyncpg-gist/gist.json`.

The `libpq`, `npgsql`, `pgjdbc`, `pglogrepl` and `pgx` directories were already there and are not mine. Nothing was built or run, and nothing in /Users/matt/Documents was touched. Paths below are relative to each repo. Four read-only sub-agents surveyed most axes; I read the benchmarks myself. I re-checked every claim marked "verified" against the source.

---

## 1. tokio-postgres / rust-postgres
**Release:** tag `tokio-postgres-v0.7.18`, crates.io 2026-06-12, commit f1cb6ec. It is the same commit as GitHub's "latest" release, `postgres-v0.19.14`. Clone URL: https://github.com/sfackler/rust-postgres (the GitHub API answers it with a 301, so the repo has moved).

- **A. Connection/config**
  - Parses key=value and URLs (`tokio-postgres/src/config.rs`, FromStr). An unknown key is an error.
  - Keys:
    - host/hostaddr/port lists;
    - connect_timeout, per address;
    - tcp_user_timeout and keepalives*;
    - `target_session_attrs`: any, read-write or read-only only, checked with `SHOW transaction_read_only` (`connect.rs`);
    - `load_balance_hosts=random`, which shuffles both hosts and IPs;
    - channel_binding, sslnegotiation.
  - None of these: env vars, service file, .pgpass. The default user is the OS user (`connect_raw.rs:109`).
  - Unix sockets (`connect_socket.rs:48`).
  - Protocol is 3.0, hard-coded (`postgres-protocol/src/message/frontend.rs:262`). There is no NegotiateProtocolVersion handling and no reconnect.
- **B. Authentication**
  - cleartext, md5, SCRAM-SHA-256 and **SCRAM-SHA-256-PLUS** (tls-server-end-point; channel_binding disable/prefer/require) (`connect_raw.rs` authenticate_sasl).
  - SCRAM caps the iteration count at 100k and runs saslprep (`postgres-protocol/src/authentication/sasl.rs`).
  - GSS, SSPI and Kerberos are rejected. OAuth, require_auth and a password callback were not found; the password is static.
- **C. TLS**
  - `SslMode` is only Disable, Prefer or Require (verified, `config.rs:46`). Verification is whatever the `MakeTlsConnect` connector does (`tls.rs`).
  - Two connectors in the repo, `postgres-openssl` and `postgres-native-tls`, which give SNI, channel binding and an ALPN helper.
  - Direct TLS since 0.7.13 (`connect_tls.rs`).
  - Certs, CRL and roots are set on the connector, not in conninfo.
- **D. Query protocol**
  - `simple_query` streams Row/CommandComplete/RowDescription, so a multi-statement string keeps its framing.
  - `prepare` makes a named `s{N}`, closed on drop.
  - **No statement cache**: a `&str` passed to `query` is prepared again on every call (`to_statement.rs`).
  - `query_typed` is one round trip on the unnamed statement.
  - **Results are always binary** (verified, `query.rs:324` `Some(1)`). The parameter format is chosen per parameter by `ToSql::encode_format`.
  - `RowStream` via `query_raw`. Portals via `Transaction::bind`/`query_portal`.
  - **Implicit pipelining** when futures are polled concurrently (`tokio-postgres/src/lib.rs:43-85`). `connection.rs` poll_write drains the request channel and flushes once.
  - No query timeout.
  - `CancelToken` reuses the session's socket and TLS settings.
  - Notices and notifications arrive as `AsyncMessage` from `poll_message`; notices are logged at info by default.
  - No large objects.
- **E. Types**
  - Built in: bool, "char", int2/4/8, oid, float4/8, the text family (citext, ltree), bytea, hstore, SystemTime, IpAddr, PgLsn.
  - Behind features: chrono, time, jiff, uuid, serde_json, geo-types, eui48, bit-vec, cidr.
  - **No NUMERIC, INTERVAL or MONEY.**
  - The array codec handles n dimensions, but `Vec<T>` rejects more than one (verified, `postgres-types/src/lib.rs:604`).
  - There is a range codec but no Rust range type.
  - `postgres-derive` derives ToSql/FromSql for enums, domains and composites.
  - Catalog lookups (TYPEINFO, enum, composite) are in `prepare.rs:19-56`, cached per client.
  - No row-to-struct mapping.
- **F. COPY:** raw `copy_in`/`copy_out`, plus typed `BinaryCopyInWriter`/`BinaryCopyOutStream` (`tokio-postgres/src/binary_copy.rs`).
- **G. Replication:** none.
- **H. Transactions:** `build_transaction` (isolation, read_only, deferrable); nesting becomes savepoints; drop queues a ROLLBACK. No retry helper.
- **I. Pool:** none in the repo (deadpool, bb8 and r2d2 are external).
- **J. Observability:** the `log` crate only.
- **K. Resilience:** failover only at connect time. `check_connection`/`is_closed` arrived in 0.7.15.
- **L. Performance:**
  - Binary results.
  - One shared `BytesMut` for writes (`client.rs` with_buf).
  - The codec splits off a whole batch of responses at once.
  - `Row` is the body plus column ranges, decoded lazily, so `&str`/`&[u8]` can be borrowed from it (`row.rs`).
- **M. Other:**
  - Runs over any AsyncRead+AsyncWrite (`connect_raw`); the sync `postgres` crate wraps it.
  - wasm through the `js` feature.
  - `codegen/` generates the type OIDs and SqlState from PostgreSQL's source.
  - 0.7.18: a DataRow column-count mismatch is now an error, not a panic.

## 2. sqlx (postgres driver)
**Release:** tag `v0.9.0`. crates.io and the tag commit say 2026-05-21; `CHANGELOG.md:8` says 2026-05-06. Commit 75bc048. Clone URL: https://github.com/launchbadge/sqlx. Paths are under `sqlx-postgres/src` unless noted.

- **A. Connection/config**
  - URL only (`options/parse.rs`). An unknown parameter is a warning.
  - Env vars: PGHOST, PGHOSTADDR, PGPORT, PGUSER, PGPASSWORD, PGDATABASE, PGSSLMODE, PGSSLROOTCERT, PGSSLCERT, PGSSLKEY, PGAPPNAME, PGOPTIONS, PGPASSFILE (`options/mod.rs:56-100`).
  - .pgpass (`options/pgpass.rs`). Unix sockets, probing the standard directories.
  - **Not found:** service file, multi-host, target_session_attrs, load balancing, connect_timeout, keepalives.
  - Startup forces DateStyle ISO and TZ UTC, and `extra_float_digits` "2" (verified, `options/mod.rs:97`; the doc says 3).
  - Protocol 3.0 (`message/startup.rs:32`).
- **B. Authentication**
  - cleartext, md5, SCRAM-SHA-256 with SASLprep.
  - SCRAM-PLUS: the name is recognized, but channel binding is not implemented (verified: GS2 header `"n,,"`, `connection/sasl.rs:14,78`).
  - No GSS, SSPI, OAuth or require_auth.
  - **No per-connect password callback.** `Pool::set_connect_options` only affects future connections (`sqlx-core/src/pool/mod.rs:555`).
- **C. TLS**
  - SSLRequest only; no direct negotiation.
  - The sslmodes misbehave (verified):
    - `Allow` is the same as `Disable` (`connection/tls.rs:24` FIXME).
    - `Require` skips verification even when a CA is given (`DummyTlsVerifier`, `sqlx-core/src/net/tls/tls_rustls.rs:130`).
    - `verify-ca` checks the CA but not the hostname.
    - `Prefer` errors if the handshake fails after an 'S', rather than falling back.
  - Backends: native-tls or rustls (ring or aws-lc). No CRL.
- **D. Query protocol**
  - `query()` uses the extended protocol with binary params and results. `execute`/`raw_sql` with no arguments use the simple protocol with text results.
  - The first execution takes 2 round trips: Parse+Describe+Sync, then Bind/Execute/Close/Sync.
  - `$N` only. Rows stream. `raw_sql` returns multiple result sets.
  - Always the unnamed portal; no cursors.
  - **LRU statement cache, 100** (`sqlx-core/src/common/statement_cache.rs`); `persistent(false)` opts out.
  - Batching: `QueryBuilder::push_values`, the UNNEST pattern, `PgBindIter` (new in 0.9).
  - **No pipelining** (verified: a comment only, `connection/executor.rs:273`).
  - No query timeout and no CancelRequest. A dropped future is drained on the next use.
  - Notices are logged only.
  - `PgListener` reconnects and re-LISTENs (`listener.rs`); notifications sent while it is down are lost.
- **E. Types**
  - money, interval, timetz built in.
  - Optional crates for numeric (bigdecimal, rust_decimal), chrono/time, uuid, inet/cidr, macaddr, bit/varbit, json/jsonb.
  - Also: all 7 geometric types, hstore, ltree, cube, and 6 range types.
  - Not found: multirange, tsvector, xml.
  - **Arrays are 1-D only** (`types/array.rs:203`).
  - Composites via PgRecordEncoder/Decoder.
  - Derives: Type, Encode, Decode, FromRow.
  - Catalog resolution by OID or name (`connection/resolve.rs`).
  - **Compile-time checked `query!`:** it describes the query against a live database and infers nullability from pg_attribute plus `EXPLAIN (VERBOSE, FORMAT JSON)` (`connection/describe.rs`). Offline mode uses the `.sqlx` directory (`sqlx-macros-core/src/query/mod.rs:97`).
- **F. COPY:** `copy_in_raw`/`copy_out_raw` and `PgCopyIn` (`copy.rs`). No typed binary COPY.
- **G. Replication:** none.
- **H. Transactions:** `begin`, and `begin_with` for a custom statement; savepoints `_sqlx_savepoint_N`; drop queues a ROLLBACK. No retry helper.
- **I. Pool** (`sqlx-core/src/pool/options.rs:143-166`)
  - Defaults: max 10, min 0, acquire_timeout 30s, idle 10m, max_lifetime 30m, test_before_acquire on (the ping is a bare Sync), fair.
  - Hooks: after_connect, before_acquire, after_release, each given the connection's age and idle time.
  - Connect backoff on refused, 53300 and 57P03 (`pool/inner.rs:334`).
  - Stats: `size()` and `num_idle()` only.
  - **Release does no DISCARD or RESET.**
- **J. Observability:** `QueryLogger` logs statements at Debug and slow ones (≥1s) at Warn (`sqlx-core/src/logger.rs`). Slow pool acquires (2s) are logged. No metrics.
- **K. Resilience:** pool connect backoff and the PgListener reconnect only.
- **L. Performance:** `PgRow` is the row's Bytes plus ranges (`row.rs:12`); 8 KiB buffered socket. **No Postgres benchmarks:** only `benches/sqlite/describe.rs`, and the `sqlx-bench` it cites does not exist.
- **M. Other:** migrations (with an advisory lock), sqlx-cli, `#[sqlx::test]` (a database per test), the Any driver, `sqlx.toml` and `SqlSafeStr` (both new in 0.9).

## 3. asyncpg
**Release:** tag `v0.32.0`, 2026-10-06, commit d701e11. Clone URL: https://github.com/MagicStack/asyncpg. Its codecs and buffers live in the submodule MagicStack/py-pgproto @ a29a6f6.

0.32 added (from the tag commit message): PG19 support; the pool's `init_size`, with `min_size` now a maintained floor; libpq-style SSL fallback; `direct_tls` now needs sslmode require or higher; cancellation bounded by the timeouts.

- **A. Connection/config**
  - URI only (`asyncpg/connect_utils.py:323`). Unknown parameters are sent as server settings.
  - Env vars: PGHOST…, PGSSL*, PGSERVICE(FILE), PGTARGETSESSIONATTRS.
  - .pgpass (`:143`).
  - Service file (since 0.31), but PGSERVICE is read at `:561`, after the file is parsed at `:455`, so it appears to have no effect (verified).
  - Multi-host, tried in order. **The full `target_session_attrs` set**, including prefer-standby (`:1201-1257`).
  - No load balancing and no keepalives.
  - `timeout=60` covers the whole connect; there is no connect_timeout key.
  - 57P03 moves to the next host.
  - Protocol 3.0 (verified, `protocol/coreproto.pyx:946`).
- **B. Authentication**
  - cleartext, md5, SCRAM-SHA-256. **No PLUS** (verified, `protocol/scram.pyx:73,97`).
  - **GSSAPI and SSPI** through the extras `gssapi` and `sspilib` (`coreproto.pyx:727-764`).
  - Cert auth.
  - **`password` may be a callable or coroutine, called on every connect** (`connect_utils.py:1070-1075`).
  - No OAuth or require_auth.
- **C. TLS**
  - disable through verify-full; the default is prefer.
  - sslrootcert, sslcrl (checks the whole chain), sslcert, sslkey, sslpassword; minimum and maximum TLS version; SSLKEYLOGFILE.
  - Direct TLS with ALPN (`:39,818`). SNI.
  - System roots are loaded only with `ssl=True`.
- **D. Query protocol**
  - `execute()` with no arguments uses the simple protocol and discards rows; everything else is extended, `$n` only.
  - **Binary format per column wherever a codec exists** (`protocol/prepared_stmt.pyx:157`).
  - No multiple result sets.
  - **LRU statement cache:** 100 entries, 300s lifetime, statements up to 15 KiB (`connection.py:442`). `statement_cache_size=0` is the PgBouncer workaround.
  - Cursors use a named portal with an Execute row limit, prefetch 50, inside a transaction only.
  - **executemany is pipelined:** Bind/Execute pairs in 32 KB packets, up to four per write, with one Sync at the end, so it is atomic (verified, `coreproto.pyx:1040-1098`). There is no general pipeline mode.
  - **Client-side timeouts:** a per-call `timeout=` and `command_timeout`. A timeout, or a cancelled task, sends a CancelRequest (`protocol/protocol.pyx:616-659`).
  - Listeners: add_log_listener, add_listener, add_termination_listener.
  - No large objects.
- **E. Types**
  - Binary codecs: numeric, date/time/interval, uuid, inet/cidr, the 7 geometric types, bit/varbit, lsn/xid/tid/snapshot.
  - json, jsonb and jsonpath decode to `str`.
  - Text-format codecs: tsvector, macaddr, money, xml.
  - **Arrays up to 6 dimensions** (`protocol/codecs/array.pyx:15`).
  - Composite, domain, range, multirange and enum are built from introspection.
  - hstore via `set_builtin_type_codec`. An unknown type falls back to text (`str`).
  - `set_type_codec` takes format text, binary or tuple.
  - Introspection is a recursive CTE over pg_type and related catalogs, run lazily for unknown OIDs, with JIT switched off while it runs (`connection.py:474-568`).
  - The row type is a C Record (`protocol/record/recordobj.c`); `record_class` customizes it.
- **F. COPY:** `copy_from_table`/`copy_from_query`, `copy_to_table`, and **`copy_records_to_table`, binary and typed**, with `where=`.
- **G. Replication:** none.
- **H. Transactions:** `transaction(isolation, readonly, deferrable)`; nesting becomes savepoints; works as an async context manager. No retry helper.
- **I. Pool** (`pool.py`)
  - Defaults (verified, `:1202-1206`): init_size, min 10, max 10, **max_queries 50000**, max_inactive_connection_lifetime 300s.
  - Hooks: connect, setup, init, reset. The queue is LIFO.
  - No health check (`is_closed` only). The floor is repaired with backoff from 1s to 60s.
  - Stats: `get_size`/`get_idle_size` and similar. `expire_connections`.
  - **Release resets the session:** rollback, then `pg_advisory_unlock_all(); CLOSE ALL; UNLISTEN *; RESET ALL;` (verified, `connection.py:1779-1785`).
- **J. Observability:** `add_query_logger` records each query with its elapsed time. No tracing or metrics.
- **K. Resilience:** host failover at connect time; one re-prepare after InvalidCachedStatementError (`connection.py:2083`).
- **L. Performance**
  - The protocol is Cython.
  - pgproto's WriteBuffer has a 1 KiB inline buffer and a Cython freelist of 256 (`py-pgproto/buffer.pyx:19-25`, `buffer.pxi:1-3`).
  - ReadBuffer's `try_consume_message` returns a pointer into the received chunk, and `_decode_row` decodes straight from it (`buffer.pyx:638`, `coreproto.pyx:1219`).
  - C Record, binary codecs, the statement cache, pipelined executemany.
  - No benchmark in the repo. The README says "on average **5x** faster than psycopg3" (`README.rst:32-39`); see §3.
- **M. Other:** `reload_schema_state`; detects Redshift and CockroachDB; 263 SQLSTATE exception classes.

## 4. psycopg 3 + psycopg_pool
**Release:** tags `3.3.6` (PyPI 2026-09-18, commit a67654d) and `pool-3.3.3` (2026-09-22, commit ab5646a). Clone URL: https://github.com/psycopg/psycopg. It wraps **libpq**, so most of A–C is libpq's.

- **A. Connection/config**
  - Env vars, service file, pgpass, keepalives and protocol limits are libpq passthroughs.
  - **Python does multi-host itself:** one attempt per host and per IP via getaddrinfo, `load_balance_hosts=random` as a shuffle, and prefer-standby rewritten as standby hosts first (`psycopg/psycopg/_conninfo_attempts.py:23-65`).
  - connect_timeout is enforced in Python per attempt: at least 2s, 130s by default (verified, `conninfo.py:23,123`).
  - An experimental SRV resolver (`_dns.py:94`).
  - `full_protocol_version` is reported (needs libpq 18). No reconnect.
- **B. Authentication**
  - Everything libpq has: SCRAM(-PLUS), GSSAPI, SSPI, cert, require_auth, and OAuth on libpq 18, all as passthrough parameters. The auth-data hook is not wrapped.
  - **Dynamic credentials:**
    - override `Connection._get_connection_params` (`connection.py:183`; the async version may itself be async);
    - since pool 3.3.0, `conninfo`/`kwargs` may be sync or async callables, called on every connect (verified, `pool: psycopg_pool/abc.py:37-48`, `docs/news_pool.rst:40`).
- **C. TLS:** libpq's; psycopg adds only `ssl_in_use`.
- **D. Query protocol**
  - Three cursor kinds: `Cursor` binds on the server; `ClientCursor` binds on the client and has `mogrify`; `RawCursor` takes `$n`.
  - **Named parameters** `%(name)s`, and `%b`/`%t` to force binary or text per parameter. Results are text unless `binary=True` per query.
  - `nextset()`/`results()`.
  - `stream()` uses single-row mode, or chunked mode on libpq 17 (`cursor.py:150`).
  - **Server-side cursors** (`ServerCursor`): DECLARE/FETCH, itersize 100, scrollable and withhold.
  - **Auto-prepare** after `prepare_threshold=5` executions, `prepared_max=100` (verified, `_preparing.py:37-40`); cleared after DDL or DISCARD.
  - **Explicit pipeline mode**, `Connection.pipeline()` (`connection.py:440`). `executemany` runs in an implicit pipeline and supports `returning=True`.
  - No client-side query timeout.
  - `cancel()`, and `cancel_safe()` using libpq 17's encrypted cancel. Ctrl-C cancels, then closes after 5s (3.3.6).
  - Notice handlers; `notifies()` generator and notify handlers.
  - Two-phase commit, `tpc_*`.
  - No large objects.
- **E. Types**
  - Text and binary adapters for: numeric/Decimal, datetime/interval, json/jsonb, inet/cidr, uuid, **n-dim arrays**, range, **multirange**, composite, enum, hstore, shapely (PostGIS), numpy scalars.
  - Not found: money, bit, tsvector. xml appears only as a docs example.
  - API: Dumper/Loader, AdaptersMap; catalog loading through `TypeInfo`/`CompositeInfo`/`EnumInfo`/`RangeInfo.fetch`.
  - Row factories: dict, namedtuple, class, args, kwargs, scalar.
- **F. COPY:** write, write_row, read, read_row, rows, set_types, in **text or binary**. Writers: LibpqWriter, QueuedLibpqWriter (a background thread), FileWriter.
- **G. Replication:** none.
- **H. Transactions:** a `transaction()` context manager; nesting becomes savepoints; a `Rollback` exception; `force_rollback`; a status enum (3.3); isolation, read_only, deferrable and autocommit properties. No retry helper.
- **I. Pool** (`pool: psycopg_pool/pool.py`)
  - Parameters: min_size 4, max_size, timeout 30, max_waiting, max_lifetime 3600 (−5% jitter), max_idle 600, reconnect_timeout 300, num_workers 3.
  - Callbacks: configure, check, reset, reconnect_failed. `check_connection` sends an empty query.
  - Methods: resize, and `drain()` (new in 3.3).
  - On return: an IDLE connection is kept, INTRANS/INERROR is rolled back, ACTIVE is closed.
  - `NullConnectionPool`.
  - **Stats** via `get_stats()`/`pop_stats()` (`pool: base.py:25-38`): pool_min/max/size/available, requests_waiting/num/queued/wait_ms/errors, usage_ms, returns_bad, connections_num/ms/errors/lost.
- **J. Observability:** logging, libpq trace, the pool stats. No OpenTelemetry.
- **K. Resilience:** the pool reconnects with backoff from 1s, doubling with ±10% jitter, up to reconnect_timeout.
- **L. Performance**
  - `psycopg_c` (Cython) speeds up: the libpq wrapper, the generators (connect, execute, fetch, pipeline), the Transformer and RowLoader, copy, `wait_c`, and the numeric, datetime, string, uuid and array loaders (`psycopg_c/psycopg_c/_psycopg/`, `types/`).
  - Results are text by default.
  - Docs claim: 100 statements at 300ms RTT take 30s, or about 0.3s pipelined (`docs/advanced/pipeline.rst`).
- **M. Other:** `psycopg.sql` composition; **PEP 750 t-string queries** (3.3, `_tstrings.py`); a CockroachDB module; a `capabilities` object.

## 5. postgres.js
**Release:** tag `v3.4.9`, 2026-04-05, commit e7dfa14. Clone URL: https://github.com/porsager/postgres. CHANGELOG.md stops at 3.2.4.

- **A. Connection/config**
  - URL (`src/index.js` parseUrl). Unknown parameters become startup parameters.
  - No key=value, service file or .pgpass.
  - Env vars: PGHOST/PORT/USER/PASSWORD/DATABASE/APPNAME/TARGETSESSIONATTRS, and `PG<OPTION>` for every option (`:476`). PGSSLMODE is not read.
  - Multi-host, with **the full `target_session_attrs` set** (`:503`). No load balancing.
  - Defaults: connect_timeout 30s, keep_alive 60s.
  - Unix sockets.
  - Protocol 3.0; NegotiateProtocolVersion is an error (verified, `src/connection.js:933`).
  - Reconnects lazily, with backoff.
- **B. Authentication**
  - cleartext, md5, SCRAM-SHA-256. No PLUS, GSS, OAuth or require_auth.
  - **The password may be a sync or async function** (`connection.js:749`).
  - An unknown auth method only gets a `console.error` (`:943`).
- **C. TLS**
  - require, allow and prefer do not verify. `verify-full` or `true` uses Node's verification, and verify-ca behaves the same.
  - A `tls.connect` options object carries certs, CA and CRL. `sslrootcert=system` is supported.
  - **sslnegotiation=direct** with ALPN (`:280`). SNI unless the host is an IP.
- **D. Query protocol**
  - Tagged templates, which are lazy Promises.
  - Dynamic fragment helpers whose output depends on the preceding keyword (insert, update, in…) (`src/types.js:153`).
  - **Text format only**, for parameters and results (`connection.js:952,967`).
  - Automatic preparation; the per-connection statement cache is unbounded, and a statement is re-prepared when invalidated.
  - A new parameterized statement costs an extra round trip (Parse+Describe+Flush, then Bind/Execute).
  - **Implicit pipelining:**
    - Each query is Bind/Execute/Sync. Up to `max_pipeline` (100) are in flight per connection.
    - The pool pipelines onto a busy connection before it queues (verified, `connection.js:156-199`; `index.js:329`).
    - **Write coalescing:** writes collect into a chunk, flushed at 1 KiB or on `setImmediate` (`connection.js:246-259`).
  - Cursors use Execute with a row limit; also forEach, describe, raw, values.
  - No query timeout. `query.cancel()` sends a CancelRequest.
  - `sql.listen` runs on a dedicated connection that reconnects and re-LISTENs.
  - **Large objects** via the `lo_*` SQL functions (`src/large.js`).
- **E. Types**
  - Native parsers: int2/4, float, bool, json/jsonb, dates, bytea. int8 and numeric come back as strings.
  - On connect, a pg_type query fetches array types (`fetch_types`).
  - Custom types are `{to, from, serialize, parse}`.
  - camel/pascal/kebab transforms.
- **F. COPY:** raw `.writable()`/`.readable()` streams. No typed COPY.
- **G. Replication: `sql.subscribe`, logical replication with pgoutput** (`src/subscribe.js`).
  - It makes a TEMPORARY slot per connect, so changes made while disconnected are lost.
  - proto_version 1; parses Relation, Insert, Update and Delete.
- **H. Transactions:** `sql.begin(opts, fn)` (returning an array pipelines the queries), `savepoint`, `sql.prepare` (PREPARE TRANSACTION), `sql.reserve()`.
- **I. Pool:** max 10, lazy; idle_timeout off; `max_lifetime` a random 30–60 min (`index.js:515`). No health check, stats or session reset.
- **J. Observability:** a `debug` function, onnotice/onparameter/onclose, and the query's origin stack on errors.
- **K. Resilience:** reconnect with backoff, cycling through hosts.
- **Defects (each verified in the source):**
  - With 2 or more hosts, connect errors are swallowed: `error()` tests `options.host[retries+1]`, but the local `retries` never increases (`connection.js:382`).
  - prefer-standby never accepts a primary: it tests `options.host[retries]`, which is always truthy (`:796`).
  - `sql.prepare`'s sanitizer is `replace(/[^a-z0-9$-_. ]/gi)` with no replacement argument, so bad characters become "undefined", and the `$-_` range lets `'` and `;` through (`index.js:254`).
  - `onnotice:false` still logs (`connection.js:916`).
- **L. Performance:** implicit pipelining, write coalescing, preparation by default, and zero-copy `subarray` framing. The byte builder is not reused. The README claims "Fastest full-featured node & deno client" (see §3).
- **M. Other:** runs on Bun, Deno and Cloudflare Workers (`cf/`); `sql.file()`; a custom `socket` option.

---

## (1) Features at least two of these have
- **Connection**
  - URL parsing (all 5); key=value (tokio-postgres, psycopg).
  - Env vars (sqlx, asyncpg, postgres.js, psycopg); .pgpass (sqlx, asyncpg, psycopg); service file (asyncpg, psycopg).
  - Multi-host with target_session_attrs (tokio-postgres partial, asyncpg, psycopg, postgres.js); `load_balance_hosts=random` (tokio-postgres, psycopg).
  - Direct TLS negotiation (tokio-postgres, asyncpg, postgres.js, psycopg via libpq).
  - **No native driver speaks protocol 3.2**: all four send 3.0. psycopg can only through libpq 18.
- **Authentication**
  - SCRAM-SHA-256 (all 5). Channel binding (tokio-postgres; psycopg via libpq).
  - GSSAPI (asyncpg, psycopg).
  - A **dynamic password or credentials callable** (asyncpg, postgres.js, psycopg and its pool).
- **Query protocol**
  - Automatic statement cache (sqlx, asyncpg, psycopg, postgres.js).
  - Binary result format (tokio-postgres, sqlx, asyncpg; psycopg opt-in).
  - Pipelining:
    - implicit: tokio-postgres, postgres.js;
    - explicit: psycopg;
    - executemany only: asyncpg.
  - Cursors or portals (tokio-postgres, asyncpg, psycopg, postgres.js).
  - CancelRequest (all but sqlx).
  - LISTEN/NOTIFY (all 5); automatic re-LISTEN after reconnect (sqlx, postgres.js).
- **Types**
  - Catalog type introspection (all 5).
  - Custom codec API (all 5).
  - Ranges (sqlx, asyncpg, psycopg); multiranges (asyncpg, psycopg).
  - n-dim arrays (asyncpg, psycopg; tokio-postgres and sqlx are 1-D only).
- **COPY:** raw COPY (all 5); **typed binary COPY** (tokio-postgres, asyncpg, psycopg).
- **Transactions:** savepoint nesting (all 5); isolation, read-only and deferrable options (all 5); two-phase commit (psycopg, postgres.js).
- **Pool**
  - Built in (sqlx, asyncpg, psycopg_pool, postgres.js).
  - Connect backoff (all 4 pools).
  - Lifetime with jitter (psycopg, postgres.js).
  - Lifecycle hooks (sqlx, asyncpg, psycopg).
  - Session reset on release (asyncpg; psycopg's rollback plus a callback).
- **Observability:** a query logger (sqlx, asyncpg, postgres.js).
- **Absent from all five:** retry helpers for serialization failures, OpenTelemetry, automatic mid-session failover.

## (2) Unusual features only one has
- **tokio-postgres:** natively implemented SCRAM-PLUS (the only one of the four native drivers); a SCRAM iteration cap; lazy borrowed decoding from the row; pluggable TLS through a trait; a wasm target.
- **sqlx:** compile-time checked queries with nullability inference and offline mode; migrations; `#[sqlx::test]`; a slow-query log; the `before_acquire` hook.
- **asyncpg:**
  - a client-side query timeout that auto-cancels;
  - a pool reset that clears advisory locks, cursors, LISTENs and settings;
  - `max_queries` per connection;
  - a termination listener;
  - the only native driver with GSSAPI and SSPI;
  - text codecs for tsvector, money and xml.
- **psycopg:**
  - an explicit pipeline API;
  - auto-prepare by threshold;
  - DECLARE server cursors;
  - client-side binding;
  - named parameters;
  - PEP 750 t-strings;
  - pool stats, `drain()`, `NullConnectionPool`;
  - encrypted `cancel_safe`;
  - a 130s default connect timeout enforced in Python.
- **postgres.js:**
  - **logical replication (pgoutput)**;
  - large objects;
  - SQL fragment builders keyed by keyword;
  - Workers/Deno/Bun support;
  - case transforms;
  - pipelining the queries of a transaction by returning an array.

## (3) Benchmark workloads, for a cross-driver harness
**MagicStack/pgbench** (commit f415bd5, 2023-06-22; this is what asyncpg's README cites)
- **Workloads** (`queries/*.json`; args are bound parameters):
  1. `select typname, typnamespace, typowner, typlen, typbyval, typcategory, typispreferred, typisdefined, typdelim, typrelid, typelem, typarray from pg_type where typtypmod=$1 and typisdefined=$2` with (-1, true): about 609 rows × 12 mixed columns.
  2. `SELECT i FROM generate_series(1,$1) AS i` with 1000: 1000 int rows.
  3. `SELECT * FROM _bytes`: 100 rows × 1000-byte bytea.
  4. `SELECT * FROM _test`: 100 rows × `int[]` of 100 elements.
  5. `COPY _test(a,b,c,d,e,f,g) FROM STDIN`: 10,000 rows of `[10, 11, 10, "TESTTESTTEST", 10.333, 12341234, "123412341234"]` per operation (int, int, int, text, float, int, text). asyncpg uses `copy_records_to_table`, pgx `CopyFrom`, psycopg TSV text. The row count is checked afterwards.
  6. The same row as an INSERT ×1000 per operation: asyncpg `executemany`, pgx `Batch` of a prepared statement, psycopg `executemany`.
  7. `SELECT 1+1`: in the repo, but not in the 2023 published run.
- **Method**
  - One dedicated connection per worker, no pool. Concurrency 10 by default (`--concurrency-levels`).
  - Each worker loops: issue the query, then materialize every row (asyncpg `fetch`, psycopg `dict_row` fetchall, pgx prepared plus `rows.Next`). Python runs under uvloop.
  - Warmup 5s, duration 30s by default (the published run used 10s).
  - Server: a temporary trust-auth cluster, or `--pghost`.
- **Metrics** (`pgbench` calc_latency_stats; `_python/pgbench_python.py` worker)
  - Per-request latency in a 10µs-bucket histogram up to `--timeout` (2s).
  - Reported: queries, qps, rows/s, latency min/mean/max/std/CV, and the 25/50/75/90/99/99.99 percentiles.
  - Each driver's headline is the **geometric mean** across queries. Output is JSON plus an HTML report.
- **Published 2023-06** (gist 0ed296e9…; Threadripper 3970X, Linux 6.3.7, concurrency 10):

  Geomean rows/s:

  | Driver | Rows/s |
  |---|---|
  | asyncpg | 2.13M |
  | pgx | 1.25M |
  | psycopg3-async | 0.43M |
  | aiopg | 0.36M |
  | node-pg | 0.26M |

  The "5x" is 2.13M / 0.43M.

  Per-workload qps, asyncpg vs psycopg3-async vs pgx:

  | Workload | asyncpg | psycopg3-async | pgx |
  |---|---|---|---|
  | 1. pg_type | 5039 | 1473 | 1939 |
  | 2. generate_series | 7711 | 2550 | 6720 |
  | 3. bytea | 19923 | 2815 | 14138 |
  | 4. arrays | 7049 | 2312 | 1524 |
  | 5. COPY | 312 | 108 | 249 |
  | 6. batch | 900 | 37 | 890 |

  Pinned versions: asyncpg 0.27, psycopg 3.1.9, pgx 5.4.1, pg 8.11.

**porsager/postgres-benchmarks** (commit 68a1b4b, 2021; this is postgres.js's claim)
- **Workloads:**
  1. `select 1 as x`
  2. `select $1 as x` with 1
  3. `select $1..$7` with int 1337, 'wat', a timestamp, null, false, bytea 'awesome', and a json array
  4. `select * from pg_catalog.pg_type where typname=$1` with 'bool'
- **Method:** each driver has a pool of max 4. A round fires all **10,000 queries at once** without awaiting, and times until the last one resolves. 3 warmup rounds, then 5 measured, with a 100ms gap. It reports mean seconds per 10,000 and the ratio to the slowest driver. Because nothing waits, it rewards pipelining.
- **Published** (i7 MacBook, PG 12.6, Node 12): postgres.js 0.100 / 0.105 / 0.231 / 0.233 s, against pg 0.322 / 0.611 / 0.815 / 1.057 s.

**Smaller in-repo benchmarks**
- **tokio-postgres:** criterion, prepared `SELECT $1::INT8`, one row, sequential: block_on, executor and spawned (`tokio-postgres/benches/bench.rs`). The sync client's comment records about 216µs local and 252µs spawned (`postgres/benches/bench.rs`).
- **psycopg** (`tests/scripts/`):
  - `bench-411.py`: 10k point SELECTs by primary key against an 8-column table, at concurrency `-c`, reporting wall time; compares psycopg2, psycopg and asyncpg.
  - `copytest.py`: COPY of 1000 rows × 10 text columns × 10 characters.
  - `dectest.py`: 500k × 10 numeric, text vs binary.
  - `waittest.py`: 2000 round trips, a copy-out, and a 100k-row fetch, reporting wall and CPU time.
  - `spiketest.py`: a pool spike with a 150ms connect delay.
  - `pipeline-demo.py`: 10k pipelined inserts.
- **sqlx:** none.

**A harness that compares with both** has three parts:
- pgbench's 7 workloads in closed-loop mode, one connection per worker at concurrency 1/10/50, reporting qps, rows/s, latency percentiles and the geomean;
- postgres-benchmarks' 4 queries in open-burst mode (10k in flight, over 4 connections), which isolates pipelining;
- client CPU time per query, which neither suite measures except psycopg's `waittest`.

Pin the server version and the hardware, and run the server and client on separate cores.
