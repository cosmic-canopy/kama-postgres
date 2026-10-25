# Survey, 2026-10-24: libpq, PostgreSQL 18.6 (tag REL_18_6, 2026-08-11)

> An agent's read-only survey for the parity triage (docs/ROADMAP.md, "Parity with the peers"). Each peer was read
> at the tag named, from a shallow clone with grep and sed; nothing was built or run. Paths are relative to the
> peer's repository at that tag. The clones were in a session scratchpad and are gone: clone the tag again to check
> a claim. "Not found" means searched for and not seen, not proven absent.

## libpq (PostgreSQL 18.6, tag REL_18_6, 2026-08-11)
Paths are relative to src/interfaces/libpq/ unless they say otherwise.

**A. Connection/config**
- The options table is `fe-connect.c:200 PQconninfoOptions[]`. Each option has an env var: PGSERVICE, PGUSER, PGPASSWORD, PGPASSFILE, PGCHANNELBINDING, PGCONNECT_TIMEOUT, PGDATABASE, PGHOST, PGHOSTADDR, PGPORT, PGCLIENTENCODING, PGOPTIONS, PGAPPNAME, PGSSLMODE, PGSSLNEGOTIATION, PGSSLCOMPRESSION, PGSSLCERT, PGSSLKEY, PGSSLCERTMODE, PGSSLROOTCERT, PGSSLCRL, PGSSLCRLDIR, PGSSLSNI, PGREQUIREPEER, PGREQUIREAUTH, PGMINPROTOCOLVERSION, PGMAXPROTOCOLVERSION, PGSSLMIN/MAXPROTOCOLVERSION, PGGSSENCMODE, PGKRBSRVNAME, PGGSSLIB, PGGSSDELEGATION, PGTARGETSESSIONATTRS, PGLOADBALANCEHOSTS.
  - keepalives*, tcp_user_timeout, replication, scram_client_key/server_key, oauth_* and sslkeylogfile have no env var.
- Connection strings can be key=value or a URI (`fe-connect.c:6759 conninfo_uri_parse`).
- Service files (`fe-connect.c:5929 parseServiceInfo`): PGSERVICEFILE, then ~/.pg_service.conf, then $PGSYSCONFDIR/pg_service.conf (lines 5951–5978). Service lookup through LDAP is also supported (`fe-connect.c:5442 ldapServiceLookup`; docs section `libpq-ldap`).
- Password file: `.pgpass`, or `pgpass.conf` on Windows (`fe-connect.c:79–81`, `7906 passwordFromFile`).
- Multi-host comes from comma lists in host, hostaddr and port.
- target_session_attrs (`fe-connect.c:1994–2005`): any, read-write, read-only, primary, standby, prefer-standby. prefer-standby makes a second pass (`SERVER_TYPE_PREFER_STANDBY_PASS2`, line 3014).
- load_balance_hosts=disable|random (`fe-connect.c:2070–2085`, 3116).
- DNS SRV: not found.
- connect_timeout applies per host/address.
- Keepalives: keepalives, keepalives_idle/interval/count and tcp_user_timeout (`fe-connect.c:2499 setKeepalivesIdle`, 2533).
- Unix sockets are supported, with requirepeer (`fe-connect.c:327`).
- Protocol 3.2:
  - `min_protocol_version` / `max_protocol_version` accept "latest" (`fe-connect.c:335–342`, 8244). `PG_PROTOCOL_LATEST` is 3.2 (`src/include/libpq/pqcomm.h:97`).
  - **The default maximum is still 3.0** unless min_protocol_version is above 3.0 (`fe-connect.c:2128–2139`).
  - NegotiateProtocolVersion is handled by `fe-protocol3.c:1444 pqGetNegotiateProtocolVersion3`. A parameter without the `_pq_.` prefix is rejected (line 1512).
  - The variable-length cancel key from 3.2 is read at `fe-protocol3.c:1574–1586`.
- Automatic reconnect: none. `PQreset`/`PQresetStart`/`PQresetPoll` are explicit calls (`libpq-fe.h:362–366`). Failover happens only at connect time, across the host list.

**B. Authentication**
- `fe-auth.c:818–883` handles AUTH_REQ_PASSWORD, MD5, GSS/GSS_CONT, SSPI and SASL/SASL_CONT/SASL_FIN.
- SCRAM-SHA-256 and SCRAM-SHA-256-PLUS (tls-server-end-point) are in `fe-auth-scram.c:401,498`, controlled by channel_binding=disable|prefer|require.
- GSSAPI/Kerberos covers authentication plus GSS transport encryption, gssencmode (`fe-secure-gssapi.c:488 pqsecure_open_gss`). gssdelegation and gsslib are also options. SSPI is Windows only.
- OAUTHBEARER (new in 18): `fe-auth.c:540–544` selects `pg_oauth_mech`. Tokens come two ways:
  - **Hook**: `PQsetAuthDataHook` with `PQAUTHDATA_OAUTH_BEARER_TOKEN`, filling `PGoauthBearerRequest`, which has an `async` callback (`libpq-fe.h:194–196,752–815`).
  - **Built-in RFC 8628 device flow**: the separate `libpq-oauth-18` module, which uses libcurl and is loaded with dlopen (`fe-auth-oauth.c:834–895`; `libpq-oauth/README`; grant type `device_code` at `libpq-oauth/oauth-curl.c:2237`). `PQAUTHDATA_PROMPT_OAUTH_DEVICE` lets the app customise the prompt.
  - Settings: oauth_issuer, oauth_client_id, oauth_client_secret, oauth_scope (`fe-connect.c:395`).
  - Docs: `doc/src/sgml/libpq.sgml:10210` (libpq-oauth).
- Certificate auth uses sslcert/sslkey. sslcertmode=disable|allow|require (`fe-connect.c:1918`).
- require_auth takes password, md5, gss, sspi, scram-sha-256, oauth and none, each negatable with `!` (`fe-connect.c:1541–1578`).
- scram_client_key/scram_server_key pass SCRAM keys through (`fe-connect.c:388`; this is the postgres_fdw/dblink use).
- Dynamic credentials: there is no password callback. Only the OAuth hook exists, plus the PGPASSWORD/passfile/password option.
- Also: `PQencryptPasswordConn` and `PQchangePassword` (`libpq-fe.h:811–812`), `PQconnectionNeedsPassword` / `PQconnectionUsedPassword` (418–419).

**C. TLS** (OpenSSL)
- sslmode: disable, allow, prefer, require, verify-ca, verify-full (`fe-connect.c:1769–1774`).
- sslnegotiation=postgres|direct (`fe-connect.c:1816`). Direct negotiation sends ALPN "postgresql" and checks it (`fe-secure-openssl.c:718,1133,1497`).
- Client certificates; sslpassword; `PQsetSSLKeyPassHook_OpenSSL` (`libpq-fe.h:830`).
- CRL: sslcrl and sslcrldir (`fe-secure-openssl.c:955–967`).
- sslrootcert=system loads the OpenSSL default roots (`fe-secure-openssl.c:911`).
- SNI: sslsni (`fe-secure-openssl.c:1118`).
- **Key logging: sslkeylogfile, new in 18** (`fe-secure-openssl.c:743,1084–1087`).
- ssl_min/max_protocol_version, with a default minimum of TLSv1.2. `PQsslAttribute` exposes connection details.

**D. Query protocol**
- Simple query: `PQexec`/`PQsendQuery`. Extended: `PQexecParams`, `PQprepare`, `PQsendQueryPrepared`, `PQdescribePrepared/Portal`, and from 17 `PQclosePrepared/Portal` (`libpq-fe.h:495–619`).
- Parameters are positional `$n` only; there are no named parameters.
- Format is chosen per parameter, but **results get a single format for all columns**: Bind writes one result format code (`fe-exec.c:1883–1884`).
- Multiple result sets come back as repeated `PQgetResult` calls.
- Row streaming: `PQsetSingleRowMode`, and from 17 `PQsetChunkedRowsMode` with `PGRES_TUPLES_CHUNK` (`libpq-fe.h:528–529,142`).
- Portals/cursors: SQL DECLARE/FETCH. `PQdescribePortal` and `PQclosePortal` exist, but there is no API to Execute a portal with a row limit (I found none).
- Prepared statements are manual. Statement cache: none. Batches: none apart from pipelines.
- Pipeline mode (`libpq-fe.h:537–541`): `PQenterPipelineMode`, `PQpipelineSync`, from 17 `PQsendPipelineSync`, and `PQsendFlushRequest`. Results include `PGRES_PIPELINE_SYNC` and `PGRES_PIPELINE_ABORTED`.
- Query timeouts: none built in (statement_timeout is a server setting).
- Cancellation: from 17, `PQcancelCreate`/`PQcancelStart`/`PQcancelPoll`/`PQcancelBlocking`. These **encrypt the cancel the same way the connection was encrypted** (`fe-cancel.c:59–68`). The old `PQcancel` and `PQrequestCancel` remain.
- Notices: `PQsetNoticeReceiver`/`PQsetNoticeProcessor`.
- NOTIFY is **polled**: `PQconsumeInput` then `PQnotifies` (`libpq-fe.h:544`).
- Fastpath: `PQfn` (`libpq-fe.h:573`).
- Large objects: the full lo_* API including 64-bit offsets, import and export (`fe-lobj.c:57–748`).
- Non-blocking I/O: `PQsetnonblocking`, `PQconnectPoll`, and from 17 `PQsocketPoll`.

**E. Types**
- No codecs at all. Values are text strings or raw binary bytes.
- Helpers: `PQescapeLiteral/Identifier/ByteaConn` (`libpq-fe.h:647–649`).
- No type registration, catalog loading or row mapping (libpqtypes is external and was not checked).

**F. COPY**
- `PQputCopyData`/`PQputCopyEnd`/`PQgetCopyData` work in any format as raw bytes (`libpq-fe.h:547–549`). The old `PQgetline`/`PQputline` remain.
- Typed binary COPY: none.

**G. Replication**
- The `replication` option takes physical (true) or database (logical) (`fe-connect.c:374`).
- The stream is carried as `PGRES_COPY_BOTH`. The replication commands are documented in `doc/src/sgml/protocol.sgml`.
- No pgoutput decoding, no slot helpers and no status-update helpers.

**H. Transactions**
- Only `PQtransactionStatus`. No helpers and no retry.

**I. Pool**
- None.

**J. Observability**
- `PQtrace` plus `PQsetTraceFlags`, with `PQTRACE_SUPPRESS_TIMESTAMPS` and `PQTRACE_REGRESS_MODE` (`libpq-fe.h:473–481`; `fe-trace.c`; hooked at `fe-misc.c:448`).
- Event callbacks: `PQregisterEventProc` (`libpq-events.h:72`).
- Error formatting: `PQsetErrorVerbosity` and `PQsetErrorContextVisibility`.
- No metrics or OpenTelemetry.

**K. Resilience**
- Multi-host and target_session_attrs at connect time only.
- After a server restart the connection is dead (CONNECTION_BAD), and the application must call `PQreset`.

**L. Performance**
- I/O buffers start at 16 KB (`fe-connect.c:5007–5009`).
- A PGresult is allocated in blocks (`fe-exec.c:112–134 PGRESULT_DATA_BLOCKSIZE`). By default the whole result is held in memory; single-row and chunked modes bound that.
- In pipeline mode, sends are coalesced and flushed at `OUTBUFFER_THRESHOLD` (64 KB) (`libpq-int.h:948`; `fe-exec.c:87 pqPipelineFlush`).
- Benchmarks: none in libpq. pgbench is the in-tree load tool, with query modes simple, extended and prepared (`src/bin/pgbench/pgbench.c:709–715`), and `\startpipeline` is grep-confirmed there as well. `src/test/modules/libpq_pipeline/libpq_pipeline.c:1007 test_pipelined_insert` is a pipelined-insert test, not a benchmark.

**M. Notable**
- `PQconnectStartParams` and `PQconnectPoll` give a fully asynchronous connect.
- `PQfullProtocolVersion` (`libpq-fe.h:412`) and `PQconnectionUsedGSSAPI`.
- `PQresultMemorySize`.
- `PQgetCurrentTimeUSec`.
