# Survey, 2026-10-24: pgjdbc 42.7.14 (tag REL42.7.14, 2026-10-07)

> An agent's read-only survey for the parity triage (docs/ROADMAP.md, "Parity with the peers"). Each peer was read
> at the tag named, from a shallow clone with grep and sed; nothing was built or run. Paths are relative to the
> peer's repository at that tag. The clones were in a session scratchpad and are gone: clone the tag again to check
> a claim. "Not found" means searched for and not seen, not proven absent.

pgjdbc tag REL42.7.14, HEAD ebdd9d0, commit date 2026-10-07. Every point below comes from grep/sed of the source; nothing was built or run.
Shorthand: `M/` = `pgjdbc/src/main/java/org/postgresql/`. Property line numbers are in `M/PGProperty.java` (92 properties).

**A. Connection/config**
- **URL format:** only `jdbc:postgresql://h1:p1,h2:p2/db?k=v&...` or `jdbc:postgresql:db`. Anything else is rejected (`M/Driver.java:parseURL` ~525-690).
- **libpq formats:** no parsing of libpq `key=value` strings or `postgresql://` URIs. A grep for `"postgresql://` found nothing.
  - URL query keys are mapped from libpq service names: `host` → `PGHOST` (`M/util/PGPropertyUtil.java:translatePGServiceToPGProperty`).
- **Precedence:** URL > Properties > service > driverconfig defaults (`Driver.java:526-534`).
- **Environment variables:** only `PGPASSFILE`, `PGSERVICEFILE` and `PGSYSCONFDIR` are read (`M/PGEnvironment.java`), plus the system properties `org.postgresql.pgpassfile` and `org.postgresql.pgservicefile`.
  - `PGHOST`, `PGPORT` and `PGDATABASE` are not read from the environment (only `getenv` calls are in jdbcurlresolver/, ssl/ and OSUtil). "PGHOST" is just a property key.
- **Service file:** `?service=` → `M/jdbcurlresolver/PgServiceConfParser.java:getServiceProperties`.
- **Password file:** `.pgpass` (Windows: `%APPDATA%/postgresql/pgpass.conf`) via `M/jdbcurlresolver/PgPassParser.java:getPassword`. Used only when no password is given (`Driver.java:668`).
- **Multi-host and targetServerType:** multi-host is supported. `targetServerType` (PGProperty:901) accepts any, primary, master, slave, secondary, preferSlave, preferSecondary, preferPrimary (`M/hostchooser/HostRequirement.java`).
  - Primary detection uses the `in_hot_standby` status (PG14+), falling back to `show transaction_read_only` (`M/core/v3/ConnectionFactoryImpl.java:1124-1142`).
- **Load balancing:** `loadBalanceHosts` shuffles hosts; `hostRecheckSeconds` defaults to 10 (`M/hostchooser/MultiHostChooser.java:35-50`).
- **DNS SRV:** not found.
- **Timeouts:**
  - `connectTimeout` defaults to 10 s.
  - `loginTimeout` defaults to 0 and runs the connect on a separate thread; `connectExecutor` (PGProperty:192) can supply that thread.
  - `socketTimeout` and `tcpKeepAlive` (default false) are applied at `ConnectionFactoryImpl.java:224-238`.
- **Unix sockets:** no built-in support (junixsocket/AFUNIX not found). Only a pluggable `socketFactory` (PGProperty:733, `M/core/SocketFactoryFactory.java`).
- **Protocol 3.2:**
  - `M/core/ProtocolVersion.java` defines `v3_0` and `v3_2`. The default request is 3.0; `protocolVersion="3.2"` is parsed as major.minor (`ConnectionFactoryImpl.java:288-306`), although the declared choices list only "3" (PGProperty:579).
  - `NegotiateProtocolVersion` is handled at `ConnectionFactoryImpl.java:811-824`; unrecognized `_pq_` options cause an error.
  - Variable-length cancel key is supported (`M/core/QueryExecutorBase.java:204`).
- **Automatic reconnect:** none. Failover happens only at connect time.

**B. Authentication**
- **Cleartext and md5:** both supported (`ConnectionFactoryImpl.java:866,896`).
- **SCRAM-SHA-256 and -PLUS:** handled in `M/core/v3/ScramAuthenticator.java` using shaded `com.ongres.scram:scram-client:3.2` (`pgjdbc/build.gradle.kts:138`).
  - Channel binding is tls-server-end-point only.
  - `channelBinding` = disable/prefer/require, default prefer (PGProperty:155). `require` refuses a non-PLUS mechanism (`ScramAuthenticator.java:66,99,129`).
  - `scramMaxIterations` defaults to 100000, a DoS guard (PGProperty:706; check at `ScramAuthenticator.java:188`).
- **GSSAPI/Kerberos:** via JSSE (`M/gss/MakeGSS.java`, which uses JAAS `LoginContext`). Related properties: `gsslib` auto/sspi/gssapi, `jaasLogin`, `jaasApplicationName`, `kerberosServerName`, `useSpnego`, `gssUseDefaultCreds`.
  - GSS encryption: `gssEncMode` = disable/allow/prefer/require, default allow (PGProperty:317; `ConnectionFactoryImpl.java:enableGSSEncrypted`).
- **SSPI:** `M/sspi/SSPIClient.java` uses waffle-jna 1.9.1 (`build.gradle.kts:119`).
- **OAuth/OAUTHBEARER:** not found. The only grep hit was the substring in "doAuthentication".
- **Cert auth:** works through TLS client certificates (see C).
- **AuthenticationPlugin:** `M/plugin/AuthenticationPlugin.java:31` is `char[] getPassword(AuthenticationRequestType)`.
  - The type enum is CLEARTEXT_PASSWORD, GSS, MD5_PASSWORD, SASL (`M/plugin/AuthenticationRequestType.java`). It receives no server data, so it can only return a password.
  - Selected with `authenticationPluginClassName`.
- **require_auth equivalent:** `requireAuth` (PGProperty:664) accepts password, md5, gss, sspi, scram-sha-256, none, or the `!` negated forms, but not a mix of the two (`M/core/AuthMethod.java:parseRequireAuth`, `checkAuth`).

**C. TLS**
- **sslmode:** disable/allow/prefer/require/verify-ca/verify-full. When unset the default is **prefer**, even though the javadoc says "require" (`M/jdbc/SslMode.java:63-71`). Setting `ssl=true` alone means verify-full.
- **Direct TLS:** `sslNegotiation` = postgres/direct (PGProperty:832). Direct mode skips GSS, sends no SSLRequest, and sets ALPN "postgresql" (`M/ssl/MakeSSL.java:43-46`; `ConnectionFactoryImpl.java:671`).
- **Client certs** (`M/ssl/LibPQFactory.java`):
  - Defaults: `sslcert` = `postgresql.crt`, `sslkey` = `postgresql.pk8`.
  - `.p12`/`.pfx` keys go to `PKCS12KeyManager`.
  - Otherwise `Pk8OrPemKeyManager` wraps `PEMKeyManager` + `LazyKeyManager`; `pemKeyAlgorithm` defaults to RSA.
  - Key passwords come from `sslpassword` / `sslpasswordcallback`.
- **sslfactory:** default `LibPQFactory`. Alternatives: `DefaultJavaSSLFactory` (JVM default trust store), `NonValidatingFactory`, `SingleCertValidatingFactory`, `DbKeyStoreSocketFactory`.
- **Root certs:** `sslrootcert` defaults to `root.crt` in the user directory and is loaded into PKIX anchors (`LibPQFactory.java:188-215`). There is no `sslrootcert=system` keyword; use DefaultJavaSSLFactory instead.
- **CRL:** only via the JVM property `com.sun.net.ssl.checkRevocation` (`LibPQFactory.java:214`). No sslcrl property.
- **SNI:** no explicit code. It is implicit through `createSocket(sock, host, port, true)` (`MakeSSL.java:39`).
- **Hostname verification:** `PGjdbcHostnameVerifier`, overridable with `sslhostnameverifier` (`MakeSSL.java:70-94`).
- **Key logging:** not found.

**D. Query protocol**
- **preferQueryMode:** simple, extendedForPrepared, extended (default), extendedCacheEverything (`M/jdbc/PreferQueryMode.java`).
- **Placeholders:** `?` is rewritten to `$n`, and `??` is an escaped literal `?` (`M/core/Parser.java:127-145`). JDBC escapes are handled in `EscapedFunctions2`. Named parameters: not found.
- **Binary transfer:**
  - The built-in binary set is bytea, int2/4/8, float4/8, numeric, date, time, timetz, timestamp, timestamptz, uuid, point, box, plus some arrays (`M/jdbc/PgConnection.java:getSupportedBinaryOids` 445).
  - `binaryTransferEnable` / `binaryTransferDisable` adjust the set.
  - Binary is used only for named statements, i.e. after `prepareThreshold` (`M/jdbc/PgStatement.java:493-497`). `prepareThreshold=-1` forces binary.
- **Server-side prepared statements:**
  - `prepareThreshold` defaults to 5; `isOneShotQuery` increments a per-CachedQuery counter (`PgStatement.java:435`).
  - Cache: `preparedStatementCacheQueries` 256, `preparedStatementCacheSizeMiB` 5, held in `LruCache` (`M/core/QueryExecutorBase.java:98`).
- **Multiple results:** `getMoreResults` (`PgStatement.java:578,1268`).
- **Streaming:** a portal with a row limit is used when fetchSize>0, the result set is forward-only and not holdable, and autocommit is off or a transaction is open (`PgStatement.java:475-479`).
  - `adaptiveFetch` needs `maxResultBuffer` (`M/core/v3/adaptivefetch/AdaptiveFetchCache.java`).
- **Batches:** all Parse/Bind/Execute messages go out with a single Sync (`M/core/v3/QueryExecutorImpl.java:674-700`).
  - The driver estimates reply size (250 B per statement plus row size) and forces a Sync and drain once the estimate reaches `MAX_BUFFERED_RECV_BYTES=64000` (lines 636-637, `flushIfDeadlockRisk` 1667).
  - Statements with unbounded result rows force a sync on every statement (line 1648).
  - The only "pipeline" mention is a comment (`M/core/QueryExecutor.java:101`); there is no libpq-style pipeline API.
- **reWriteBatchedInserts:** merges rows into multi-VALUES statements in power-of-two blocks, capped at min(65535/params, 32768) (`M/jdbc/PgPreparedStatement.java:transformQueriesAndParameters` 1808; `M/core/v3/BatchedQuery.java:MAX_VALUE_BLOCK`). `reWriteBatchedInsertsSize` lowers the cap.
- **Timeouts and cancel:** `setQueryTimeout` arms a shared Timer (`PgStatement.java:startTimer` 1032, `StatementCancelTimerTask`).
  - `sendQueryCancel` opens a new **plaintext** socket through the plain socketFactory, with no TLS (`QueryExecutorBase.java:188-230`). Bounded by `cancelSignalTimeout` 10 s.
- **Notices:** become SQLWarnings (`QueryExecutorImpl.java:1027`).
- **LISTEN/NOTIFY:** `PGConnection.getNotifications(int timeoutMillis)` (`M/PGConnection.java:76`).
- **Fastpath:** the API is marked obsolete in javadoc, and methods are `@Deprecated` (`M/fastpath/Fastpath.java:78,135`). `LargeObjectManager` still uses it (`M/largeobject/LargeObjectManager.java:59-110`).
- **CallableStatement:** `escapeSyntaxCallMode` = select/callIfNoReturn/call.

**E. Types**
- **Core type map:** `M/jdbc/TypeInfoCache.java:84-112`. json/jsonb come back as `PGobject`; money maps to Double / `PGmoney`; bit is Boolean; varbit is String.
- **Registered PGobject types:** geometric types (`PGbox`, `PGcircle`, `PGline`, `PGlseg`, `PGpath`, `PGpoint`, `PGpolygon`), `PGmoney` and `PGInterval` (`PgConnection.java:861-869`).
- **Numeric:** binary via `ByteConverter.numeric` (`PgResultSet.java:2908`).
- **getObject(Class):** supports UUID, InetAddress (inet text), LocalDate, LocalTime, LocalDateTime, OffsetDateTime, OffsetTime and PGobject subclasses (`M/jdbc/PgResultSet.java:~4076-4100`). Instant: not found.
- **Other types:** hstore via `M/util/HStoreConverter.java`; xml via `PgSQLXML`. macaddr/tsvector exist only as OID constants (`M/core/Oid.java:99-101`).
- **Not supported:** ranges/multiranges, citext and cidr: not found. `createStruct` throws notImplemented (`PgConnection.java:1539`). Composite types report `Types.STRUCT` only; enums map to VARCHAR (`TypeInfoCache.java:277-282`).
- **Arrays:** n-dimensional arrays are binary-encoded for bool, bytea, float, int, text and varchar (`M/jdbc/ArrayEncoding.java`). Decoding covers more types (`ArrayDecoding.java`).
- **Custom types:** `addDataType(String, Class<? extends PGobject>)` (`PGConnection.java:149`). Catalog lookups query `pg_catalog.pg_type` (`TypeInfoCache.java:254,416,444`).

**F. COPY**
- `M/copy/CopyManager.java` provides copyIn/copyOut/copyDual, raw streams over Reader, InputStream, `ByteStreamWriter`, Writer and OutputStream, plus `PGCopyInputStream` / `PGCopyOutputStream`.
- Typed binary COPY from rows: not found (no PGCOPY header code).

**G. Replication**
- `M/replication/`: `PGReplicationConnection.replicationStream()`, `createReplicationSlot()` and `dropReplicationSlot` (logical and physical builders).
- Builder options include `withSlotOption(s)`, `withStatusInterval`, `withStartPosition` and `withAutomaticFlush`; temporary slots via `withTemporaryOption`.
- `PGReplicationStream` offers `read()` / `readPending()` returning a raw ByteBuffer, plus `setAppliedLSN`, `setFlushedLSN` and `forceUpdateStatus`.
- No pgoutput, wal2json or test_decoding decoder (not found).

**H. Transactions**
- **Read-only:** `readOnly` and `readOnlyMode` = ignore/transaction/always (PGProperty:617).
- **Savepoints:** `PSQLSavepoint`.
- **autosave** = never/always/conservative (PGProperty:101). Conservative mode sets `SAVEPOINT PGJDBC_AUTOSAVE`, rolls back only when `willHealOnRetry` (`QueryExecutorImpl.java:583-586`), and then re-executes once (`PgStatement.java:445-455`). `willHealOnRetry` is true for:
  - SQLSTATE 26000 (invalid statement name), or
  - 0A000 from routine RevalidateCachedQuery ("cached plan must not change result type") (`QueryExecutorBase.java:425-461`).
- **cleanupSavepoints:** RELEASEs the savepoint after success.
- **flushCacheOnDdl** (new, default true, PGProperty:294): re-prepares server plans after DDL.
- **Retry helper for 40001:** not found; it exists only as `PSQLState.SERIALIZATION_FAILURE`.

**I. Pool**
- `PGPoolingDataSource` is deprecated since 42.0.0 (`M/ds/PGPoolingDataSource.java:66-70`). It has initial/max connection settings only, with no health check.
- `PGConnectionPoolDataSource` / `PGPooledConnection` are for external pools; on handle reuse they roll back, clear warnings and restore autocommit (`PGPooledConnection.java:146-158`).

**J. Observability**
- `java.util.logging` only. `loggerLevel` / `loggerFile` are deprecated and ignored (PGProperty:424-441; `Driver.java:setupLoggerFromProperties` is empty).
- Wire trace: FINEST-level ` FE=>` / `<=BE` messages (Parse/Bind/Execute/DataRow at `QueryExecutorImpl.java:1791,1845,2041,2649`).
- JMX, Micrometer, OpenTelemetry: not found.

**K. Resilience**
- On an IOException the connection is aborted (`QueryExecutorImpl.java:472,706`). There is no reconnect.
- `isValid()` sends an empty simple query (`PgConnection.java:1579-1604`).
- Failover is connect-time only: `GlobalHostStatusTracker` keeps a static per-host status map, rechecked per `hostRecheckSeconds`.
- `PGPooledConnection` fires `connectionErrorOccurred`.

**L. Performance**
- **Buffers:** `VisibleBufferedInputStream` 8 KB; send buffer is min(maxSendBufferSize=8192, max(8192, SO_SNDBUF)) (`M/core/PGStream.java:304-306`). `sendBufferSize` / `receiveBufferSize` set the socket options.
- **Rows:** one `byte[][]` per row (`M/core/Tuple.java`).
- **Transaction preamble:** `sendQueryPreamble` adds a BEGIN before the first query when autocommit is off (`QueryExecutorImpl.java:723`).
- **Benchmarks** (`benchmarks/src/jmh/.../benchmark/`, JMH):
  - `statement/InsertBatch`: batch vs rewrite vs unnest-struct vs unnest-arrays vs COPY, with p1 16/128/1024 and p2 1/4/8/16/128.
  - `tfb/Update`: TechEmpower update, batch vs single, 20-1000.
  - Other statement benchmarks: `UpdateBatch`, `ParseStatement`, `ProcessResultSet`, `BindArray`, `BindBoolean`, `BindTimestamp`, `ProcessBoolean`, `BlobWrite`.
  - Also: `largeobject` read/write, UTF8 encode/decode, hex encoding, timestamp conversion, `PGInterval`, `LongParser`, `IntSet`, `StreamReceiveInteger`, `DatabaseMetadata`, finalize connection/statement, `EscapeProcessing`.
  - No published numbers in `benchmarks/README.md` (10 lines) or `docs/`.

**M. Other**
- `quoteReturningIdentifiers` (PGProperty:600).
- `stringtype` = unspecified/varchar.
- `logServerErrorDetail`.
- `groupStartupParameters`: deprecated.
- `options` is sent in the startup packet.
- `assumeMinServerVersion` controls putting `application_name` / `replication` in the startup packet (`ConnectionFactoryImpl.java:466-491`). Otherwise `runInitialQueries` sets extra_float_digits and application_name (line 1076).
- Startup always sends client_encoding=UTF8, DateStyle=ISO and TimeZone.
- A warning is logged for servers older than 9.1 (`PgConnection.java:302`).
- XA: `M/xa/PGXAConnection.java` uses PREPARE TRANSACTION / COMMIT PREPARED (line 362).
- `alterUserPassword`, `escapeIdentifier`/`escapeLiteral` and `getParameterStatuses` are on `PGConnection`.
