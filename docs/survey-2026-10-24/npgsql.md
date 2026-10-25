# Survey, 2026-10-24: Npgsql v10.0.3 (2026-05-27)

> An agent's read-only survey for the parity triage (docs/ROADMAP.md, "Parity with the peers"). Each peer was read
> at the tag named, from a shallow clone with grep and sed; nothing was built or run. Paths are relative to the
> peer's repository at that tag. The clones were in a session scratchpad and are gone: clone the tag again to check
> a claim. "Not found" means searched for and not seen, not proven absent.

Npgsql v10.0.3 (tag v10.0.3, commit d3768398, dated 2026-05-27). Every claim below comes from grep/read of the source. Nothing was built or run.

**A. Connection/config**
- Connection strings are key=value only, via `DbConnectionStringBuilder` (`src/Npgsql/NpgsqlConnectionStringBuilder.cs`). Searching for "postgresql://" and "postgres://" in src finds nothing, so URIs are **not supported**.
- PG* env vars honored (`src/Npgsql/PostgresEnvironment.cs`): PGUSER, PGPASSWORD, PGPASSFILE, PGSSLCERT, PGSSLKEY, PGSSLROOTCERT, PGCLIENTENCODING, PGTZ, PGOPTIONS, PGTARGETSESSIONATTRS, PGSSLNEGOTIATION, PGGSSENCMODE, PGREQUIREAUTH, PGAPPNAME.
- **Not honored** (grepped the whole repo): PGHOST, PGPORT, PGDATABASE, PGSSLMODE, PGSERVICE, PGCONNECT_TIMEOUT. There is no service file support (pg_service / ServiceFile: not found).
- Password file: `Passfile` keyword, then PGPASSFILE, then `~/.pgpass` (`%APPDATA%\postgresql\pgpass.conf` on Windows). See `PostgresEnvironment.PassFileDefault`, `src/Npgsql/PgPassFile.cs` and `Internal/NpgsqlConnector.Auth.cs`.
- Multi-host: comma-separated `Host` (`NpgsqlMultiHostDataSource.cs:35`). A comma in Host selects the multi-host data source (`NpgsqlSlimDataSourceBuilder.cs:794`).
  - `TargetSessionAttributes` enum: Any, ReadWrite, ReadOnly, Primary, Standby, PreferPrimary, PreferStandby (`TargetSessionAttributes.cs`).
  - `LoadBalanceHosts` is round-robin (`NpgsqlMultiHostDataSource.cs:309,349`).
  - `HostRecheckSeconds` defaults to 10.
  - Host state comes from `select pg_is_in_recovery()` + `SHOW default_transaction_read_only` (`Internal/NpgsqlConnector.cs:826-827`) and from the ParameterStatus values `default_transaction_read_only` / `in_hot_standby` (`:3216,3221`).
- DNS SRV: not found.
- Timeouts: `Timeout` (connect) defaults to 15 s (`NpgsqlConnectionStringBuilder.cs:947`); `Command Timeout` defaults to 30 s (`NpgsqlCommand.cs:89`).
- Keepalives: `KeepAlive` is an app-level keepalive query on a timer (`NpgsqlConnector.cs:403-407`). `TcpKeepAlive`, `TcpKeepAliveTime` and `TcpKeepAliveInterval` set socket options (`NpgsqlConnector.cs:1472-1494`).
- Unix sockets: a rooted Host path maps to `<dir>/.s.PGSQL.<port>`. A leading `@` gives the Linux abstract namespace (`\0` prefix), in `NpgsqlConnectionStringBuilder.cs:IsUnixSocket` (1565-1587).
- Protocol: hard-coded 3.0 (`Internal/NpgsqlConnector.FrontendMessages.cs:414`, `3 << 16`). There is no NegotiateProtocolVersion handling: no 'v' entry in `Common.cs:BackendMessageCode`, and the BackendKeyData secret is an int32. So protocol 3.2 is **not supported**.
- No automatic statement retry or reconnect. Failover only happens at connection open (see K).
- Data source entry points:
  - `NpgsqlDataSource.Create(...)` (`NpgsqlDataSource.cs:251`).
  - `NpgsqlDataSourceBuilder.Build()` / `BuildMultiHost()` (`NpgsqlDataSourceBuilder.cs:595,601`).
  - `NpgsqlMultiHostDataSource.WithTargetSession(...)`, `CreateConnection(TargetSessionAttributes)` (`:70,122`).

**B. Authentication** (`Internal/NpgsqlConnector.Auth.cs`)
- Supported methods: cleartext (:45), MD5 (:50,286), SASL SCRAM-SHA-256 and SCRAM-SHA-256-PLUS (:98-262).
  - The -PLUS variant uses `tls-server-end-point` binding only (:260).
  - `Channel Binding` is Disable/Prefer/Require, default Prefer (`NpgsqlConnectionStringBuilder.cs:710`, enum :1801).
- GSS/SSPI go through .NET `NegotiateAuthentication` (:61-65,331-372).
  - Related settings: `Kerberos Service Name` (default "postgres"), `Include Realm`, `UseNegotiateOptionsCallback`.
  - GSS *encryption* is supported via `GSS Encryption Mode` (Disable/Prefer/Require) in `NpgsqlConnector.cs:GSSEncrypt` (671).
- OAuth / OAUTHBEARER: `grep -ri oauth src` finds nothing, so **not supported**.
- Cert auth works by sending client certs over TLS (see C).
- `Require Auth` keyword plus PGREQUIREAUTH: flags Password, MD5, GSS, SSPI, ScramSHA256, None, with `!` negation. Mixing positive and negative entries is rejected (`NpgsqlConnectionStringBuilder.cs:729,757-768`, `RequireAuthMode` :1876).
- `UsePeriodicPasswordProvider(provider, successRefreshInterval, failureRefreshInterval)` (`NpgsqlDataSourceBuilder.cs:364`, `NpgsqlSlimDataSourceBuilder.cs:328`):
  - Runs on a Timer, not on open.
  - On success the Timer is re-armed with `successRefreshInterval`; on exception it logs and re-arms with `failureRefreshInterval` (`NpgsqlDataSource.cs:RefreshPassword` 412-428).
  - The first open waits for the initial refresh task (:380-393).
  - The provider's token is only cancelled on data source dispose.
- `UsePasswordProvider(sync, async)` is called on every physical open and both callbacks are required (`NpgsqlSlimDataSourceBuilder.cs:363`). There is also a settable `NpgsqlDataSource.Password` (:364).
- Password-less IAM / Azure / Entra examples: not found in src.

**C. TLS**
- `SslMode`: Disable, Allow, Prefer (default), Require, VerifyCA, VerifyFull (`NpgsqlConnectionStringBuilder.cs:1736`). Prefer and Require do **not** validate the certificate (`NpgsqlConnector.cs:1189-1192`).
- `SslNegotiation`: Postgres or Direct, plus PGSSLNEGOTIATION (:1767; `NpgsqlConnector.cs:1010,1082`). ALPN is set to "postgresql" (:283,1238).
- Client certs:
  - Connection string: `SSL Certificate`, `SSL Key`, `SSL Password` (PEM or PFX), with env and `~/.postgresql/postgresql.crt|key` defaults.
  - Builder: `UseClientCertificate(s)`, `UseClientCertificatesCallback`, `UseSslClientAuthenticationOptionsCallback` (`NpgsqlDataSourceBuilder.cs:231-283`).
- Revocation: `Check Certificate Revocation` maps to `X509RevocationMode.Online` (`NpgsqlConnector.cs:1236`).
- Root CA: `Root Certificate`, then PGSSLROOTCERT, then `~/.postgresql/root.crt`, loaded with ImportFromPemFile (:1196,2063). Also `UseRootCertificate(s)[Callback]`. A "system" root-cert value is not found.
- SNI: `TargetHost = host` (:1233).
- Key logging (SSLKEYLOGFILE / KeyLog): not found.
- Other: `UseUserCertificateValidationCallback` (:219). `TrustServerCertificate` is obsolete and does nothing (:1459). The transport is `SslStream` (:1229).

**D. Query protocol**
- User commands always use the extended protocol: Parse/Bind/Describe/Execute(0)/Sync (`NpgsqlCommand.cs:Write` ~1060-1130).
  - Simple 'Q' is used only internally: savepoints (`NpgsqlTransaction.cs:212`), COPY, type loading, and pregenerated BEGIN/DISCARD.
  - `Execute(0)` means no portal row limits, so no cursor/portal fetching API.
- Parameters: `@name`/`:name` are rewritten to `$n` by `SqlQueryParser.cs` (:21,123-137), and legacy semicolon multi-statements are split.
  - Controlled by the AppContext switch `Npgsql.EnableSqlRewriting` (default on, `NpgsqlCommand.cs:97`).
  - With it off, only positional `$1` works, and named parameters throw (:944).
- Results are requested in binary. Text can be forced with `AllResultTypesAreUnknown` / `UnknownResultTypeList` (first statement only) (`NpgsqlCommand.cs:350,375,1848-1856`).
- Readers: multiple result sets via NextResult. `CommandBehavior.SequentialAccess` (`NpgsqlDataReader.cs:143`), `GetStream`/`GetTextReader` (+Async) (:1450,1517), and `GetData` → `NpgsqlNestedDataReader`, which is not allowed in sequential mode (:1363).
- Preparation:
  - Explicit `Prepare()`.
  - Auto-prepare: `Max Auto Prepare` default 0 (off) with LRU recycling; `Auto Prepare Min Usages` default 5. `PreparedStatementManager.CandidateCount = 100`; eviction picks least usages, then oldest `LastUsed` (:121-144).
- `NpgsqlBatch`: all commands are written, then one Sync, unless `EnableErrorBarriers` / `AppendErrorBarrier` adds a Sync per command. That is one round trip.
  - Writing runs concurrently with reading to avoid deadlock (comment at `NpgsqlCommand.cs:1534-1543`, `ShouldSchedule` :1223).
  - "pipelin" grep: no hits.
- Cancellation and timeouts:
  - CancellationToken support.
  - A CancelRequest goes on a new connection that runs `SetupEncryption`, so it is TLS/GSS-encrypted per SslMode (`NpgsqlConnector.cs:DoCancelRequest` 2232-2265).
  - `Cancellation Timeout` defaults to 2000 ms (:2168).
- Notifications: `Notice` and `Notification` events; `Wait`/`WaitAsync` (`NpgsqlConnection.cs:943,954,1453-1531`).
- Fastpath: not found (only the FunctionCall message code exists in `Common.cs:26`).
- `NpgsqlLargeObjectManager` is still present in v10 but marked `[Obsolete]`; it wraps `lo_*` SQL functions (`NpgsqlLargeObjectManager.cs:13`).

**E. Types** (`Internal/Converters/*`, `Internal/ResolverFactories/*`)
- Numeric: decimal is the default. BigInteger only via ExtraConversions (`ExtraConversionsTypeInfoResolverFactory.cs:89`). Money maps to decimal.
- Date/time: DateTime, DateTimeOffset, DateOnly, TimeOnly, TimeSpan, NpgsqlInterval (`AdoTypeInfoResolverFactory.cs:217-258`).
- JSON: json/jsonb via System.Text.Json (JsonDocument, JsonElement, JsonNode…) plus `EnableDynamicJson` (POCOs). jsonpath is supported (:152).
- Network: inet/cidr as IPAddress, NpgsqlInet, IPNetwork, NpgsqlCidr; macaddr/macaddr8 as PhysicalAddress (`NetworkTypeInfoResolverFactory.cs:26-50`).
- bit/varbit → BitArray. Geometric types: Point, Line, LSeg, Box, Path, Polygon, Circle. Full-text: tsvector, tsquery.
- Text-like: xml, citext, refcursor and name map to string only (no XmlDocument) (:101-103). hstore → Dictionary.
- ltree/lquery/ltxtquery, cube (NpgsqlCube), record (object[] or tuples).
- Ranges (NpgsqlRange), multiranges, n-dim arrays, enums (`MapEnum`), composites (`MapComposite`), domains (`PostgresDomainType`).
- pgvector is not in this repo (grep finds nothing). In-repo plugins: Npgsql.NetTopologySuite, Npgsql.GeoJSON (PostGIS), Npgsql.NodaTime, Npgsql.Json.NET.
- Extensibility: `AddTypeInfoResolverFactory(PgTypeInfoResolverFactory)` (`NpgsqlDataSourceBuilder.cs:423`).
- Catalog loading: a `pg_type` query (with pg_range, multirange, domain, enum and composite queries) in `PostgresDatabaseInfo.cs:GenerateLoadTypesQuery` (120). `ConfigureTypeLoading` offers LoadTableComposites, EnableTypeLoading, SetTypeLoadingSchemas (`NpgsqlTypeLoadingOptions.cs`).
- `ServerCompatibilityMode`: None, Redshift (obsolete, does nothing), NoTypeLoading (:96-113). `ReloadTypes[Async]` at `NpgsqlConnection.cs:1909`.
- No row→struct mapper in Npgsql proper.

**F. COPY** (`NpgsqlConnection.cs:1123-1391`)
- `BeginBinaryImport` / `BeginBinaryExport`.
- `BeginTextImport` / `BeginTextExport` return `NpgsqlCopyTextWriter` / `NpgsqlCopyTextReader`; CSV goes through these.
- `BeginRawBinaryCopy` returns `NpgsqlRawCopyStream`.

**G. Replication** (`src/Npgsql/Replication/`)
- `PhysicalReplicationConnection`: CreateReplicationSlot, ReadReplicationSlot, StartReplication.
- `LogicalReplicationConnection`: `CreateLogicalReplicationSlot` / `StartLogicalReplication` in `Internal/LogicalReplicationConnectionExtensions.cs`.
- Common: `DropReplicationSlot(wait)`, `IdentifySystem`, `TimelineHistory`, `Show`, `SetReplicationStatus`, `SendStatusUpdate`, `WalReceiverStatusInterval` (default 10 s) and `WalReceiverTimeout` (`ReplicationConnection.cs:138-711`).
- pgoutput: protocol V1-V4 (`PgOutputProtocolVersion.cs`); streaming Off/On/Parallel; binary, messages, two_phase. Message classes include Stream* and Prepare/CommitPrepared/RollbackPrepared.
- test_decoding: supported (`TestDecoding/`).
- wal2json and BASE_BACKUP: not found.

**H. Transactions**
- `BeginTransaction(IsolationLevel)`; Snapshot maps to REPEATABLE READ and Chaos throws (`NpgsqlTransaction.cs:89`, `NpgsqlConnection.cs:624`). BEGIN is prepended lazily.
- No deferrable or read-only API (grep finds no DEFERRABLE / READ ONLY).
- Savepoints: Save, Rollback(name), Release (+Async). Dispose rolls back if still pending (`NpgsqlTransaction.cs` ~300-345).
- No retry helper. `PostgresException.IsTransient` covers 40001, 40P01, 55P03, 57P01 and others (`PostgresException.cs:205-230`); `NpgsqlException.IsTransient` covers IO, socket and timeout errors (:45).

**I. Pool** (`PoolingDataSource.cs`)
- Defaults: Min 0, Max 100, `Connection Idle Lifetime` 300 s, `Connection Pruning Interval` 10 s, `Connection Lifetime` 3600 s (checked on checkout, `CheckIdleConnector` :216-236).
- Pruning: it samples the idle count every interval. Samples = ceil(IdleLifetime / PruningInterval). It sorts the samples, takes the median, and closes that many idle connectors while the count is above Min (:101-104, 412-450).
- No eager warm-up and no health ping on checkout (only an `IsBroken` check). Lock-free idle Channel.
- `UsePhysicalConnectionInitializer(Action, Func<Task>)`, sync and async (`NpgsqlDataSourceBuilder.cs:584`).
- Session reset is deferred: DISCARD ALL is prepended to the next use, or, if statements are prepared, `SET SESSION AUTHORIZATION DEFAULT; RESET ALL; CLOSE ALL; UNLISTEN *; pg_advisory_unlock_all(); DISCARD SEQUENCES; DISCARD TEMP` (`NpgsqlConnector.cs:516,2672-2696,2711-2765`).
  - This is skipped with `No Reset On Close` or multiplexing.
- Pool statistics are internal (`NpgsqlDataSource.cs:83`) and exposed only via metrics.
- Multiplexing (`MultiplexingDataSource.cs`):
  - Commands go into a bounded channel (4096) drained by a single write loop that never awaits I/O.
  - It picks an idle or new connector; at max capacity it goes "over capacity" onto the connector with the fewest in-flight commands.
  - Writes are coalesced until `Write Coalescing Buffer Threshold Bytes` (default 1000).
  - Restrictions: no sync execution (`NpgsqlCommand.cs:1583`), no explicit Prepare (:682), no multi-host (`NpgsqlSlimDataSourceBuilder.cs:907`).

**J. Observability**
- ActivitySource "Npgsql" (`NpgsqlActivitySource.cs:15`).
  - Span names: "postgresql" for text commands, "CALL/SELECT <name>" for procedure/table commands, "CONNECT <db>" for physical open.
  - Tags: db.query.text, db.system.name, db.namespace, server.address/port, db.npgsql.* (prepared, data_source, connection_id, rows), error.type, db.response.status_code.
  - Event: "received-first-response".
- `NpgsqlTracingOptionsBuilder` offers command/batch/COPY filters, enrichment callbacks, span-name providers, `EnableFirstResponseEvent`, `EnablePhysicalOpenTracing`.
- Meter "Npgsql" (`MetricsReporter.cs:54-117`): db.client.operation.duration, db.client.connection.count / .max, db.client.operation.failed, plus npgsql.{executing, bytes_written, bytes_read, pending_requests, timeouts, create_time, prepared_ratio}.
- EventSource "Npgsql".
- `Npgsql.OpenTelemetry` provides `AddNpgsql` and `AddNpgsqlInstrumentation`.
- Logging: Microsoft.Extensions.Logging via `UseLoggerFactory`; parameter logging is opt-in (`EnableParameterLogging` / `Log Parameters`); `Include Error Detail` keyword. No wire-level trace found.

**K. Resilience**
- On a broken connector with a transient error or a critical SQLSTATE (53*, 57P01, 57P02, 57P03, 58*, F0*, XX*), the host is marked Offline for HostRecheckSeconds and the pool is cleared (`NpgsqlConnector.cs:2496-2507`, `PostgresErrorCodes.cs:468-487`).
- Also `ClearPool` / `ClearAllPools` / `ClearDatabaseStates`.
- No retry policy in this repo (EF Core is external).

**L. Performance**
- Binary format by default. Read/Write buffers 8192 bytes, pooled with `ArrayPool` (`NpgsqlReadBuffer.cs:92,114`). The ColumnInfo cache is pooled. Batches are pipelined in one round trip; auto-prepare and multiplexing are available.
- READMEs claim TechEmpower top-contender status but publish no numbers (`README.md:47`).
- Benchmarks (`test/Npgsql.Benchmarks/`):
  - Command and connection paths: CommandExecuteBenchmarks (NonQuery/Scalar/Reader, with param, prepared), Commit, ConnectionCreation (vs SqlClient), ConnectionOpenClose (pooled, non-pooled, NoResetOnClose, with prepared, vs SqlClient), Prepare (unprepared vs auto vs explicit at 0-10 joins).
  - Read paths: GetFieldValue (nullable/value/ref/object), ReadRows (generate_series 1-1000), ReadColumns, ReadArrays (int, nullable int, string; 1-100k).
  - Writes and COPY: Insert (unbatched vs batched vs COPY), CopyImport, CopyExport, WriteVaryingNumberOfParameters.
  - Internals and transport: ResolveHandler (type resolution), UnixDomainSocket vs TCP, TypeHandlers/* (converter Read/Write for Int16-64, Single, Double, Numeric, Money, Text, Uuid, Composite).

**M. Other**
- `NpgsqlSlimDataSourceBuilder` for trimming and NativeAOT, with opt-in `Enable*` features (Arrays, Ranges, Multiranges, Records, FullTextSearch, LTree, Cube, TransportSecurity, IntegratedSecurity, NetworkTypes, GeometricTypes, JsonTypes…) (:572-745). There is a `test/Npgsql.NativeAotTests` project.
- `Npgsql.DependencyInjection` adds `AddNpgsqlDataSource`, `AddNpgsqlSlimDataSource`, `AddMultiHost*`.
- `ArrayNullabilityMode`: Never, Always, PerInstance. Other options: `Enlist` (System.Transactions via `VolatileResourceManager.cs`), `EnableStoredProcedureCompatMode` switch, `CloneWith`, `UnprepareAll`, `NpgsqlDataAdapter`/`NpgsqlCommandBuilder`, `NpgsqlSchema` / `GetSchema`.
