# Survey, 2026-10-24: pgx v5.11.0 (2026-09-07) and pglogrepl master 662581bb (2026-10-03; it has no tags)

> An agent's read-only survey for the parity triage (docs/ROADMAP.md, "Parity with the peers"). Each peer was read
> at the tag named, from a shallow clone with grep and sed; nothing was built or run. Paths are relative to the
> peer's repository at that tag. The clones were in a session scratchpad and are gone: clone the tag again to check
> a claim. "Not found" means searched for and not seen, not proven absent.

Everything below comes from reading source with grep, sed and cat only. Nothing was built or run.

**Repos:** pgx is at tag v5.11.0, commit 5e583fa7, dated 2026-09-07. pglogrepl is at master 662581bb, dated 2026-10-03, and its go.mod requires pgx v5.9.1 (`pglogrepl/go.mod:7`).

**A. Connection/config**
- Accepts URIs and key=value strings: `pgconn/config.go:ParseConfig` (:343) and `ParseConfigWithOptions` (:351), with `parse_url.go` and `parseKeywordValueSettings` (:769).
- Env vars (`parseEnvSettings` :701): PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD, PGPASSFILE, PGAPPNAME, PGCONNECT_TIMEOUT, PGSSLMODE, PGSSLKEY, PGSSLCERT, PGSSLROOTCERT, PGSSLPASSWORD, PGSSLSNI, PGSSLNEGOTIATION, PGTARGETSESSIONATTRS, PGSERVICE, PGSERVICEFILE, PGOPTIONS, PGTZ, PGMIN/MAXPROTOCOLVERSION, PGCHANNELBINDING, PGREQUIREAUTH.
- Service file: `parseServiceSettings` (:861), using jackc/pgservicefile. `servicefile` is also accepted inside the connection string (:340).
- .pgpass: read at :610 via jackc/pgpassfile, only when no password is set.
- Multi-host: each host becomes an entry in `Config.Fallbacks` (:58, :302, :606). `connectPreferred` (`pgconn.go:248`) tries them in order.
- target_session_attrs: read-write, read-only, primary, standby, prefer-standby and any (:620-634), implemented as `ValidateConnectTargetSessionAttrs*` (:1124-1184).
- load_balance_hosts: not found. The only related helper is `stdlib/sql.go:RandomizeHostOrderFunc` (:184). DNS SRV: not found.
- connect_timeout: :484, applied per host (`pgconn.go:248`).
- TCP keepalives: no keepalive parameters. The code relies on the Go default `net.Dialer{}` (:1085).
- Unix sockets: any host that is an absolute path (`NetworkAddress` :230).
- Protocol 3.2: `min_protocol_version`/`max_protocol_version` accept 3.0, 3.2 and latest (`parseProtocolVersion` :1197). Max defaults to 3.0 (:653). `NegotiateProtocolVersion` is handled at `pgconn.go:525`.
- Automatic reconnect or failover on an existing conn: not found. Failover only happens at connect time through Fallbacks.
- Hooks: `ValidateConnect` (:72), `AfterConnect` (:76), `DialFunc` (:41), `LookupFunc` (:42), `BuildFrontend` (:43).

**B. Authentication** (`pgconn.go:connectOne`)
- cleartext (:453), md5 (:463), and SCRAM-SHA-256 / SCRAM-SHA-256-PLUS (`auth_scram.go:38-39`).
- Channel binding is tls-server-end-point (`auth_scram.go:234`), with `channel_binding` = disable/prefer/require (`config.go:672`).
- GSSAPI/Kerberos needs a plug-in: `pgconn/krb5.go:RegisterGSSProvider` (:25), e.g. otan/gopgkrb5 (README:201). `krbsrvname` is supported (config.go:525). gssencmode: not found.
- SSPI: "AuthTypeSSPI is unimplemented" (`pgproto3/frontend.go:445`).
- OAuth: OAUTHBEARER (`pgconn.go:476`, `auth_oauth.go:oauthAuth`), with the token supplied by `Config.OAuthTokenProvider` (config.go:91).
- Cert auth: via sslcert/sslkey.
- Dynamic credentials: `pgxpool.Config.BeforeConnect` (`pgxpool/pool.go:126`). GetPassword/PasswordFunc: not found. Only `GetSSLPasswordFunc` exists (config.go:28).
- require_auth: `pgconn/require_auth.go`, with config at config.go:683.

**C. TLS** (`config.go:configTLS` :883)
- sslmode: disable, allow, prefer (the default), require, verify-ca, verify-full.
- `sslnegotiation=direct` sets ALPN "postgresql" and upgrades prefer to require (:903).
- Client certs are supported. Encrypted keys work via `sslpassword` or the GetSSLPassword callback (:1017).
- `sslrootcert=system` loads the system pool and forces verify-full (:913).
- SNI: `sslsni`, default 1, sets ServerName (:1058).
- sslcrl: not found. KeyLogWriter / sslkeylogfile: not found (you would have to set it yourself on `Config.TLSConfig`).

**D. Query protocol**
- Both simple and extended protocol are supported (`pgconn.go:Exec` :1205, `ExecParams` :1263).
- QueryExecMode values (`conn.go:652-708`):
  - CacheStatement (default): auto-prepare named statements, 1 round trip.
  - CacheDescribe: cache only the description, unnamed statement.
  - DescribeExec: describe every time, 2 round trips, safe with schema changes.
  - Exec: extended protocol, param types inferred from Go types, text format.
  - SimpleProtocol: client-side interpolation.
- Named params: `named_args.go:NamedArgs`/`StrictNamedArgs`, plus `StructArgs`/`StrictStructArgs`.
- Per-column result format: `QueryResultFormats` and `QueryResultFormatsByOID` (conn.go:729/732).
- Multiple result sets: `MultiResultReader` (pgconn.go:1636).
- Rows stream by default (`rows.go:baseRows.Next` :242).
- Portal / fetch-size / cursor API: not found. Prepare/Deallocate are at conn.go:320/381.
- Statement cache: LRU (`internal/stmtcache/lru_cache.go:NewLRUCache`), sized by `StatementCacheCapacity` and `DescriptionCacheCapacity` (conn.go:32/36).
- Batches: `batch.go:Batch`/`QueuedQuery` and `conn.go:SendBatch` (:951).
- Pipeline mode: `pgconn.go:StartPipeline` (:2495).
- Cancellation:
  - The default handler is `DeadlineContextWatcherHandler`, which sets a net.Conn deadline (config.go:472, pgconn.go:3071).
  - `CancelRequestContextWatcherHandler` (:3088) is opt-in.
  - `CancelRequest` (:1097) uses TLS when the main conn is TLS (:1138). It supports variable-length 3.2 secret keys.
- Notices and notifications: `OnNotice`, `OnNotification`, and `WaitForNotification` (pgconn.go:1171, conn.go:421).
- Fastpath: only the pgproto3 messages (`pgproto3/function_call.go`). No high-level API found.
- Large objects: `large_objects.go:LargeObjects` (Create/Open/Read/Seek/Truncate).

**E. Types** (`pgtype/pgtype_default.go`)
- All of these have codecs that handle both binary and text: numeric, date, time, timestamp, timestamptz, interval, inet/cidr, macaddr/macaddr8, bit/varbit, point, line, lseg, box, path, polygon, circle, tsvector, ranges, multiranges, n-dim arrays, composite (binary only if every field supports it, `composite.go:40`), enum, hstore, ltree, uuid.
- json, jsonb and xml support both formats but prefer text (`json.go:16-21`).
- jsonpath and aclitem are text-only (`TextFormatOnlyCodec`).
- tsquery, money and citext: not found.
- Not registered by default: hstore, ltree, enums, domains and composites need `LoadType`/`LoadTypes`.
- pgvector: not found. PostGIS comes from the third-party twpayne/pgx-geos (README:164). gofrs-uuid and shopspring-decimal are separate modules (README:161-162).
- Registration API: `Map.RegisterType` (pgtype.go:273), `RegisterDefaultPgType` (:288), `conn.go:LoadType` (:1299, handles array/composite/domain/enum/range/multirange), `derived_types.go:LoadTypes` (:177).
- Row mapping: `rows.go:CollectRows`, `ForEachRow`, `RowToStructByName`/`ByPos`/`ByNameLax`, `RowToMap`. Plans: `Map.PlanScan` and `ScanPlan` (pgtype.go:366/1069).

**F. COPY**
- `copy_from.go:Conn.CopyFrom` (:265) always uses `copy ... from stdin binary` (:202). Sources: `CopyFromSource`, `CopyFromRows`, `CopyFromSlice`, `CopyFromFunc`. Table names via `pgx.Identifier` (conn.go:97).
- Raw COPY: `pgconn.go:CopyTo` (:1392) writes raw CopyData to an io.Writer, and `CopyFrom` (:1451) reads from an io.Reader. Format is whatever the SQL says (text, CSV or binary), with no decoding.

**G. Replication**
- pgx has no dedicated replication setting. `replication=database` passes through as a startup runtime param (`pglogrepl/README.md:65`). CopyBoth is handled in `pgproto3/copy_both_response.go`.
- pglogrepl functions:
  - `pglogrepl/pglogrepl.go:IdentifySystem` (:121), `TimelineHistory` (:171).
  - `CreateReplicationSlot` (:218; options are only Temporary, SnapshotAction and Mode; no two_phase or failover), `DropReplicationSlot` (:268).
  - `StartReplication` (:307), logical or physical (:32).
  - `StartBaseBackup`/`NextTableSpace`/`FinishBaseBackup`/`UploadManifest` (:492-688).
  - `ParsePrimaryKeepaliveMessage`, `ParseXLogData`, `SendStandbyStatusUpdate` (:759), `SendStandbyCopyDone` (:800).
- pgoutput decoding:
  - v1: `pglogrepl/message.go:Parse` (:675).
  - v2 streaming: `pglogrepl/messageV2.go:ParseV2` (:113), covering StreamStart/Stop/Commit/Abort.
  - v3 two-phase (BeginPrepare/Prepare/CommitPrepared): not found. v4 parallel abort LSN: not found (`StreamAbortMessageV2` has only Xid/SubXid).
- wal2json appears only in the example, which just prints raw WALData (`pglogrepl/example/pglogrepl_demo/main.go:142`).

**H. Transactions** (`tx.go`)
- `TxOptions` (:42) has IsoLevel, AccessMode, DeferrableMode, BeginQuery and CommitQuery.
- Nested `Begin` uses savepoints (`dbSimulatedNestedTx` :299).
- Closure helpers: `BeginFunc`/`BeginTxFunc` (:402/421).
- Retry for 40001 or deadlocks: not found.

**I. Pool** (`pgxpool/pool.go`, built on jackc/puddle/v2 :15)
- Settings: MaxConns (default max(4, NumCPU)), MinConns, MinIdleConns, MaxConnLifetime (1h), MaxConnLifetimeJitter, MaxConnIdleTime (30m), HealthCheckPeriod (1m), PingTimeout (:19-192). Connection-string forms are `pool_*` (:346-353).
- Hooks: BeforeConnect, AfterConnect, BeforeAcquire (deprecated), PrepareConn, AfterRelease, BeforeClose, ShouldPing.
- Ping on acquire: the default pings if the conn was idle more than 1s (:265). Acquire retries up to maxConns+1 times, destroying expired or failed conns (:615-680). Acquire timeout comes from the ctx.
- `Stat()` fields: AcquireCount, AcquireDuration, AcquiredConns, CanceledAcquireCount, ConstructingConns, EmptyAcquireCount, EmptyAcquireWaitTime, IdleConns, MaxConns, TotalConns, NewConnsCount, MaxLifetimeDestroyCount, MaxIdleDestroyCount (`stat.go`).
- Release: there is no DISCARD ALL (grep finds none). A conn that is closed, busy, or not idle (TxStatus != 'I') is destroyed (`pgxpool/conn.go:32`).
- Warm-up: `createIdleResources(max(MinConns, MinIdleConns))` runs in a goroutine at start (:336).
- Multiplexing: not found.

**J. Observability**
- `tracer.go`: QueryTracer, BatchTracer, CopyFromTracer, PrepareTracer, ConnectTracer. `pgxpool/tracer.go`: AcquireTracer (:10), ReleaseTracer (:26).
- `tracelog/tracelog.go:TraceLog` and `multitracer/tracer.go:New`.
- OpenTelemetry is third-party only (exaring/otelpgx, README:171).
- Wire trace: `pgproto3/frontend.go:Trace(w, TracerOptions)` (:129), similar to PQtrace.

**K. Resilience**
- No reconnect or retry on a single conn.
- `pgconn/errors.go:SafeToRetry` (:13). stdlib maps it to ErrBadConn (`stdlib/sql.go:512`).
- The default `OnPgError` closes the conn on FATAL (config.go:475).
- After a server restart, the pool drops broken conns at release (IsClosed check), at acquire (ping), and in health checks.

**L. Performance**
- Results are binary by default: per-OID `PreferredFormat` (`extended_query_builder.go:47`, e.g. `pgtype/int.go:1290`).
- Buffer reuse: `internal/iobufpool` used by `pgproto3/chunkreader.go`.
- Zero-copy access: `Rows.RawValues` (rows.go:357).
- Writes are buffered in `Frontend.wbuf` and sent on `Flush` (`pgproto3/frontend.go:86-107`).
- Deadlock avoidance: `pgconn/internal/bgreader` plus a slow-write timer (`pgconn.go:2173`).
- Allocation reporting: there are no `ReportAllocs` calls in the main bench files.
- Benchmark files:
  - `bench_test.go` (53 benchmarks): ConnectClose; MinimalUnprepared/Prepared selects per cache mode; PointerPointer; Write{2..10000}RowsVia{Insert,MultiInsert,BatchInsert,Copy}; MultipleQueries batch vs non-batch × cache mode; SelectMany enum; SelectRows Scan/PgConnExec*/CollectRows RowToStruct*.
  - `pgconn/benchmark_test.go`: Connect, Exec, ExecPrepared, plus PossibleToCancel variants.
  - `pgconn/benchmark_private_test.go`: CommandTag parsing.
  - `pgtype/integration_benchmark_test.go` (70): text vs binary decode of int4→int*/numeric→float64/Numeric across rows×columns, plus Int4Array of 10/100/1000.
  - `pgtype/datetime_bench_test.go`: date/timestamp text codecs.
  - `pgxpool/bench_test.go`: AcquireAndRelease, MinimalPreparedSelect.
  - `stdlib/bench_test.go` and `stdlib/bench_go1.27_test.go`: scan and string-array workloads.
  - `internal/sanitize/sanitize_bench_test.go`.
- Published benchmark numbers: not found. The README only claims "faster" (README:25), and the CHANGELOG only mentions removing memoization (:339).

**M. Other notable**
- stdlib `database/sql` adapter: `OpenDB`, `OpenDBFromPool`, `OptionResetSession`, plus Go 1.27 RowsColumnScanner support (CHANGELOG 5.11.0).
- `pgxtest.RunWithQueryExecModes` runs tests across exec modes. `internal/pgmock` is a scripted fake backend; there is also an external jackc/pgmock.
- `Hijack`/`Construct` (pgconn.go:2257/2283).
- Simple-protocol arguments are escaped client-side (`conn.go:sanitizeForSimpleQuery` → `internal/sanitize`).
- Hooks for custom context-cancel behaviour and frontend: `BuildContextWatcherHandler` and `BuildFrontend`.
- `MaxProtocolMessageBodyLen` (config.go:45).
- target_session_attrs errors are sentinels you can match with errors.Is (CHANGELOG 5.11.0).
- `QueryRewriter` interface (conn.go:735).
