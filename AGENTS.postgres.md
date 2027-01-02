# @kama/postgres — what is true in THIS repo

The two generated files carry the general rules: `AGENTS.md` covers the language, and `AGENTS.package.md`
covers what a publishable library needs. `kama agents install` writes both, so they are **not**
hand-edited; a re-install rewrites them. This file is the project-specific third, and it is the one to
edit.

**Read [docs/ROADMAP.md](docs/ROADMAP.md) first.** It gives the order of work. Read
[KAMA_GAPS.md](KAMA_GAPS.md) for the compiler gaps this package has hit.

- **A gap goes in KAMA_GAPS.md the moment it is hit**, reduced to a repro and run on the named compiler.
  The kama project reads that file and fixes from it, usually within a session. So do not build a
  workaround you would not want to delete. If a workaround is unavoidable, name it in the entry.

**The package needs kama ≥ 0.10.0**, declared as `"kama"` in every manifest here, and pinned in CI. That is the
release it is built and tested with, and the first with everything this package relies on:
- a non-fatal write to a closed socket;
- a `Sendable` `TcpStream`;
- `recvTimeout`;
- `std::digest` HMAC/PBKDF2;
- Unix sockets, connected without blocking;
- TCP keepalive;
- `std::process::currentUser` and the account's home directory;
- `IoError` as a kind and the OS's code (`match (e.kind())`), with `Interrupted`;
- `FileKind`, and `File.metadata()` on an open file;
- `std::unicode` normalization, for SASLprep;
- typed tag holes (`Template<C>`) and `type adapter`, for the `pg` tag and `PgParam`;
- serde's `MissingField` and `@field(default)`, which `rowAs` relies on;
- `IoError.osMessage()`, for libpq's strerror text;
- floats printed in their shortest form, as PostgreSQL prints them;
- a `break` in a `match` arm that leaves the loop (KPG-32);
- `Metadata.owner`, for libpq's rule that a root-owned key may be 0640 (KPG-31);
- serde's `DeErrorKind` contract (`failWith(kind:)`, `errorKind()`, `peekKind`, `readNumberText`, `unknownField`),
  which `decode.kama`'s reader and `query.kama`'s writer implement;
- one copy of an adapter's vtable in a release build (KPG-38, 0.9.543);
- a view's `~dtor`, run when its borrow window closes (KPG-35, 0.9.658);
- a window opened through an enclosing window's alias freezes that alias (KPG-40), and std's JSON imports beside
  this package (KPG-39), both first released in 0.9.673;
- a release build with `std::process` beside `std::concurrent` on macOS (KPG-41, 0.9.679), which the pool and the
  restart tests need;
- channels that return `Result` (`Undelivered<T>`, `RecvError`), a `Result` that cannot be dropped unnoticed
  (`_ = expr;` is the explicit discard), and `fn uint8 main()` (KR-214 and the exit status, both 0.9.690);
- the refusal of code that cannot run (0.9.707), and `std::net`'s `Poller` over epoll and kqueue, filling a caller's
  `Events` (KR-230, 0.9.717–0.9.718, first tagged in 0.9.719). KR-230 removed `std::net::Ready`, so no source builds on
  both sides of it;
- `kama pkg install` unpacking a registry package on Windows, from an empty store and in any shell (KPG-46, 0.9.734).
  The source builds on 0.9.719, but a Windows user could not install it before 0.9.734.
- std's renames in v0.9.1073, where no source builds on both it and v0.9.841: `IoError.make`, `DeError.make`,
  `SocketAddr.make`, `Rng.fromSeed`, `Poller.open()`, `SliceReader.fromText(text:)`, `Parseable::<T>.parse(text:)` (was
  `std::fmt::parse`), `core::env::env` and `core::env::args`, the `Deserializer` member `duplicateKey`, `give` on a
  consuming call (`join()`, a `StringWriter`'s `finish()`), and no constant starting with `_` (`RECORD_ARRAY`).

## What is true here and nowhere else

- **Native protocol, as much kama as possible.** This package speaks the PostgreSQL v3 wire protocol in kama over
  `std::net`. There is no libpq, and today no `csrc/` and no `csources`.
  - **C or C++ only where kama is not a reasonable route** (the maintainer, 2026-10-24).
  - The default is kama whenever it can be done in kama.
  - **Calling an OS or system library from kama is kama, not C.** kama binds a C function from its header
    (`extern fn`) and a C struct by layout (`type extern value`). std does this for epoll, kqueue, AFD and
    `BCryptGenRandom`, and Windows' SSPI or a platform's GSSAPI would be the same: no `csrc/`.
  - C source comes in for one of two reasons:
    - a blocker: what kama's FFI cannot express, such as a function-like macro or a header that needs a `#define`
      first (SSPI's `security.h` wants `SECURITY_WIN32`). That is a few lines of glue;
    - scale: the kama route would be very large next to C, so C is much faster or easier. Vendoring Mbed TLS
      rather than rewriting it is the example.
  - Scale is weighed and stated in the design, never assumed. Before this ruling, the rule read "no C".
  - Either way, the seam is the thinnest possible, glue only, under AGENTS.package.md's rules for the C seam, and
    everything else stays in kama.
  - TLS comes from the sibling package `@kama/tls` (`../kama-tls`), which vendors Mbed TLS. That is the only native
    code in the dependency tree today.
  What postgres needs from TLS that the package lacks is added THERE, with its own tests, not worked around here.
  - All three manifests (root, `tests/unit`, `tests/integration`) take it from the registry (`"version": "^0.3.0"`),
    pinned by their `kama.lock`, so CI and a consumer build the published bytes. 0.3.0 is the floor since postgres
    0.7.0: it is the first that builds on kama 0.10.0. Postgres 0.6.0 raised it to 0.2.0, for Mbed TLS 4.1.2's security fixes, which no 0.1.x has. 0.1.9 was the first that builds on kama 0.9.1073 (0.1.7 was the first on Windows, 0.1.6 the first on kama 0.9.707 and later). (0.1.3 was the first whose `TlsError` is `Sendable`, which `PgError`,
    which carries one, must be.)
  - To develop against an unpublished change in `../kama-tls`, give each manifest a `kama.local.json` (gitignored,
    never published) with `"overrides": { "@kama/tls": { "path": "<relative path to kama-tls>" } }`, then
    `kama pkg install`. postgres can only publish once that change is in a published `@kama/tls`.

- **Two test programs, neither typed from memory, and the examples.**
  - `tests/unit` is hermetic. It needs no server and no network, and runs through `tools/test.sh`, debug
    and release.
    It includes a scripted fake server (`fake_server.kama`) that drives `Connection` through every startup and
    query path, hostile ones included: a reply a byte at a time, writes three bytes at a time, silence, hangups.
    `garble_test.kama` changes each reply of its conversations in turn, ten ways, seeded (`FakeServer.garbled`, a
    `Garble`): the client must never panic, and a protocol error must end the session. A new kind of reply goes into
    one of its exercises. `PGTEST_GARBLE_SEEDS=N` runs more seeds, and `PGTEST_GARBLE_TRACE=1` names each case first.
  - `tests/integration` needs a live server. `tools/test-integration.sh` starts each version itself (all of
    14–19 by default, 18 on Windows, `--version N` for one) and runs the suite debug and release. A last leg per version
    (`PGTEST_RESTART=1`) runs only `restart_test.kama` and then `pool_restart_test.kama` (the pool across a restart, and
    while the server is down). Both stop, start and restart the server through `tools/pg.sh` (`PGTEST_PGSH`) with
    `std::process`, in the release build. Never run the leg beside anything else that uses the same server. `types_test.kama` reads every
    codec vector on each version: its binary bytes, its text both ways, and its kama value sent back.
  - **The examples** (`examples/<name>/`, seven programs) are tests too. Each checks what it reads back and exits 1 if
    anything is wrong.
    - `tools/test.sh` builds them. `tools/test-integration.sh` runs each per version from its own directory, debug in
      plaintext and release over `sslmode=verify-full`, with `env -i`: the `PG*` variables and a scratch `HOME`.
    - An example takes its connection string from its first argument, or `""` for libpq's environment.
    - Their tables are temporary.
    - Their `kama.lock`s pin the newest `@kama/tls` the range admits, as a consumer's would.
  - **Every ```` ```kama ```` block in README.md is code from an example**: a run of consecutive lines, indentation
    aside. `tools/check-readme.sh` checks it, and `tools/test.sh` runs the check. To change a block, change the
    example and copy its lines.
  - `tools/mutate.sh <file> [--version N]` tests the tests. Each mutation in `tools/mutations/*.json` changes the
    source in a copy of the tree and must make the case it names fail. A test is not called good until one does.
  - Vectors come from upstream by script:
    - RFCs for the crypto;
    - libpq's own URI regression file for connection strings;
    - a live server's `*_send()` functions for binary codecs (`tools/gen-codec-vectors.sh`, which writes the same
      file for both test programs);
    - for configuration and authentication, libpq itself (`tools/gen-libpq-test-cases.sh`): the cases of
      PostgreSQL's `001_password.pl` and `006_service.pl`, and the container's libpq asked live about
      `.pgpass` files, service files and settings. The same script asks the server which `replication` values make
      a walsender, and which `options` and PGDATESTYLE values choose a DateStyle (a sentinel style set first, two
      ways: a value that chose one shows it both times).
    - for SASLprep, PostgreSQL's `test_saslprep` module and the SCRAM verifiers a live server stores
      (`tools/gen-saslprep.sh`).
    - for TLS (`tools/gen-ssl-vectors.sh`, no server needed): `001_ssltests.pl`'s host-name cases with upstream's
      certificates embedded, and every case of `005_negotiate_encryption.pl`, run as written against stubs; and a TLS
      table in `tools/gen-libpq-test-cases.sh`, each case asked of the container's libpq with the same files.
    - for pipelines, the traces of libpq's `libpq_pipeline` test (`tools/gen-pipeline-vectors.sh`). The unit tests
      replay them, comparing each frontend line through a port of fe-trace.c's regress format (`trace.kama`).
    - for which server a connect settles on, `001_stream_rep.pl` and `003_load_balance_host_list.pl`
      (`tools/gen-session-vectors.sh`); and a `target_session_attrs` table in `tools/gen-libpq-test-cases.sh`,
      asked of a libpq on the host network against the primary and its standby.
    - for the session reset, Npgsql's own source (`tools/gen-reset-vectors.sh`): its statements, their version gates,
      and DISCARD ALL.
    - for Windows:
      - libpq's `win32.c`, PostgreSQL's `win32error.c`, mingw-w64's headers and the UCRT's own `strerror`, for the OS's
        words (`tools/gen-win32-errors.sh`, Windows only);
      - the psql of EDB's Windows build, asked live about each WIN32 branch a server can show
        (`tools/gen-libpq-win-cases.sh`, replayed by `windows_test.kama`).

    A message this client prints is libpq's message, compared exactly. Where libpq prints a type byte with `%c`, the
    byte prints as C prints it, through `postgres::protocol::cFormat`: an ASCII byte as itself, a NUL ending the message
    there, and any other byte as U+FFFD, since a message here is UTF-8. The one exception is where libpq quotes
    OpenSSL ("SSL error: %s", "could not load private key file \"%s\": %s"): there the frame is libpq's and the words are
    @kama/tls's, and the tests compare the frame (`sameAsLibpq` in tests/integration/src/tls_libpq_test.kama).
  - The unit tests' FakeServer runs Mbed TLS as the server when made with `secure`, and plays the server
    `005_negotiate_encryption.pl` configures (TLS on or off, injection points, its pg_hba lines) in policy mode,
    behind a `Dialer` that opens one per connection and reports each server's events.
  - `tools/test-integration.sh` runs the whole integration suite a third time per version, over TLS
    (`PGTEST_SSLMODE=require`). A test whose point is plaintext uses `plainConninfoFor`.

- **`tools/pg.sh` is the server.**
  - It runs the official `postgres:N` image (14–18, plus 19 beta) under podman or docker, and
    `tests/integration/server/` configures it.
  - **On Windows it runs natively** (`tools/pg-native.sh`), since there is no container runtime there.
    - It uses EDB's binaries zip for 18, pinned by SHA256 and unpacked into `out/pg-18`.
    - The rest matches the container: initdb with the same configuration (`00-setup.sh` is shared), the same roles,
      ports and environment file, a standby by `pg_basebackup -R`, and `pg_ctl` for stop, start and restart.
    - It listens on loopback only, since binding every interface raises Windows Firewall's prompt.
    - `pg_ctl` runs with every handle detached. On Windows the server it starts inherits them, and would hold a
      caller's pipe open for as long as it runs.
  - There is one role per authentication method: `kp_trust`, `kp_password`, `kp_md5`, `kp_scram`,
    `kp_cert`, `kp_ssl_only` and `kp_nossl`. A test picks the method by picking the user.
  - `kp_saslprep` has a password that SASLprep changes, so it logs in only if this client prepares it as the
    server did.
  - `kp_md5_scram` has `md5` in pg_hba but a SCRAM-stored password, so the server runs SCRAM. This is
    upstream's md5 section of `001_password.pl`.
  - The database `kp_notice` raises a NOTICE on every login (a login event trigger, 17 and later), for testing
    startup notices.
  - The database `kp_style` has its own DateStyle (German) and IntervalStyle (sql_standard). This client's
    DateStyle=ISO startup parameter outranks the first, and it does not send the second. `tools/pg.sh up` makes a
    server from before it again.
  - `tools/pg.sh stop|start|restart` act on the primary's own container: a fast shutdown (the image's STOPSIGNAL is
    SIGINT), with PGDATA kept. `up` starts a stopped server again rather than making a new one.
  - `tools/pg.sh smoke` logs in once per method with the container's own psql. When an integration test
    fails, run it first: it separates "the server is misconfigured" from "the client is wrong".
  - A hot standby streams from each server: `kama-pg-N-standby` on port 544N (`PGTEST_STANDBY_PORT`), made with
    `pg_basebackup -R` as the role `kp_repl`. The two containers share a network, `kama-pg-net-N`, with the aliases
    `primary` and `standby`. `target_session_attrs` and `load_balance_hosts` are tested against both.
  - The test PKI is generated into `out/test-certs` by `tools/gen-test-certs.sh` and is never tracked.
    `kama publish` refuses a tracked `*.key`, and so does the registry.

- **Typed column access is a free function: `column::<T>(rows:, row:, index:)`**, addressed as libpq's
  `PQgetvalue(res, row, col)` is, with `columnOpt::<T>` for a column that can be NULL and `rowAs::<T>(rows:,
  row:)` for a whole row into a `@generate(Deserializable)` type.
  - A method cannot take type parameters, and kama has decided that stays so (KPG-8).
  - They are bounded on `Deserializable<T>`, the contract primitives, `std::uuid::Uuid`,
    `std::time::{Timestamp, Date}` and `@generate` structs already share. That matters because a package
    cannot add a contract to a type it does not own (SPEC: retroactive conformance is gone).
  - `src/decode.kama` decodes a column by its type, then serves it to `T.deserialize` through a `Deserializer`.
    The rules are in that file's header: an integer reads into a type at least as wide as its column's, never
    narrower; every column reads as a string, its PostgreSQL text; NULL reads only into an Optional.
  - `Rows` holds no `Shared`, so it stays `Sendable`. A row does not carry the column descriptions, which is
    why the functions take the result and a row index rather than a row.
  - The non-generic `valueReader`/`rowReader` do the work and hold the `friend` grants, so each instance of the
    generic functions stays small.
  - `rowAs` follows kama's serde: a field with no column is an error unless it is `Optional` (None) or
    `@field(default)` (its declared value). The derive decides that, not the reader.
  - A read is refused when the reader failed, even if `T.deserialize` returned `Ok` (`unlessFailed`): std's
    collections return `Ok` and empty when the value is not an array (KPG-49).

- **One reader, driven by a queue.** `Connection.readRows` reads every result, and checks each message's place
  against the queue of commands sent (`queue`, of `PipelineCommand`s), as libpq's PGcmdQueueEntry does. A plain
  query, a cached statement, a pipeline and a batch all go through it.
  - A server error is returned once the server is ready, and FATAL or a message out of place ends the session.
  - While a result is open (`busy`), every other call is refused with libpq's "another command is already in
    progress".
  - In pipeline mode every synchronous call is refused with libpq's words.
- **The statement cache is on by default** (`postgres::session::StatementCache`, pgx's design).
  - A miss is Parse with a name (`sc0`, `sc1`, …) plus Describe; a hit is Bind and Execute, one round trip.
  - Before Parse, eviction makes room, queueing a Close.
  - An unknown query with the cache off still describes first: Parse and Describe, then Bind, Execute and Sync.
  - A server error about a statement names `sc…`, not the unnamed statement. A test that compares a message with
    the unnamed statement in it uses an uncached connection (`overUncached` in the unit tests).
- **A session reset is Npgsql's** (`Connection.resetSession`, `src/session/reset.kama`).
  - It rolls back an open block, then resets, in one write. It is sent at once, not in front of the next command as
    Npgsql sends it, so a failure is the caller's. A failed reset closes the connection.
  - DISCARD ALL goes when nothing is prepared. Otherwise the long form keeps the cache's statements. "Prepared" is a
    named statement in the cache, or `statementsOpen` above 0, so anything new that prepares or closes a user statement
    must keep that count.
  - `ping()` is an empty query. A pool's release reads `isClosed()`, `pipelineStatus()` and `transactionStatus()`.
- **A cancel goes the way the session went.** `postgres::session::CancelRoute` keeps a copy of the `Config`, the
  host index and the `DialTarget`, and `Opener` dials it again. A cancel runs the session's encryption plan, sends
  CancelRequest, and waits for the server to close. A query timeout cancels through the same route, then waits the
  grace period.
- **A transaction is a borrow window:** `borrow conn.transaction() as tx { … }` (`src/transaction.kama`, and the mint
  and its helpers under "scoped transactions" in `src/connection.kama`).
  - The mint sends BEGIN, or SAVEPOINT inside a block. The view's `~Transaction` calls `Connection.settleWindow`,
    which rolls back unless the transaction is over.
  - "Over" means the view ended it (`done`), or the server reported a block ended since the mint: `txEnded` counts
    ReadyForQuery's returns to idle, through `ready(status:)`. Every ReadyForQuery handler goes through `ready`.
  - A view holds no resource, so `began()`'s error waits on the `Connection` (`unbegun`), claimed once.
  - A rollback the window cannot do closes the connection (`settle`, `abandon`), as pgx's Rollback does. `settle()` is
    also the pool's rollback on release.
  - The `@viewable` contract `Transactional` is not exported: a consumer opens the window without importing it.
- **Parameters are `PgParam`s** (`src/query.kama`), a contract this package declares, with `type adapter`s for
  the primitives, `DynamicArray`, `Optional` (None is NULL), std's `Uuid`, `Timestamp` and `Date`, and its own
  types. Each writes itself through a `Serializer`. `Query.add(value:)` and the `pg` tag's holes
  (`Template<PgParam>`) both take one. A value goes binary when it is its type's own kind, and as text for the
  server's input function otherwise.

- **A connection is libpq's, step for step.**
  - `Config` resolves settings in libpq's order, and every setting is either honoured or refused with a clear
    error. Nothing is silently ignored, and a keyword libpq does not know is refused, even one set with
    `ConnInfo.set`. The exceptions are libpq's own: `sslcompression`, `krbsrvname`, `gsslib`, `gssdelegation` and
    `oauth_*`, which a libpq built as this client is accepts and does not read (phases 13 and 11 honour them).
  - It departs from libpq in one startup parameter: DateStyle=ISO, as pgjdbc and sqlx send it, unless PGDATESTYLE or
    `options` chooses a style (`Config.buildStartup`; `options` is read as the server splits and walks it).
    IntervalStyle is not sent, since PgBouncer before 1.20 refuses it.
  - Every ParameterStatus goes through `Connection.nextMessage` and `setParameter`. A client_encoding other than UTF8
    ends the session there, at startup or after a SET. DateStyle and IntervalStyle are kept, and every result is
    stamped with them (`Rows`' `dateStyle` and `intervalStyle`, "" for ISO and postgres): `collect` stamps at the end,
    with the style at either end of the query, because a server reports a change just before ReadyForQuery (since
    PostgreSQL 14). A text date or interval under another style decodes to `Cell::Opaque`, which reads only as a
    string, and a typed read's failure names the style.
  - This client is libpq built with SSL (Mbed TLS) and without GSSAPI, and says so in libpq's words. On Windows it is
    also without SSPI, which a real Windows libpq always has; phase 13 (Kerberos) adds both.
  - On Windows it takes libpq's WIN32 branches, each a `@compileFor(OS_WINDOWS)` twin beside the Unix code:
    - the home is APPDATA's `postgresql` (KPG-42), with no default socket directory;
    - Windows' `is_absolute_path`, and no file permission checks;
    - `requirepeer` refused, and keepalives as `SIO_KEEPALIVE_VALS` sets them;
    - a cancel's reset taken as its close, and the OS's words as `winsock_strerror` and `_dosmaperr` give them.

    A new platform branch gets a twin, a case in `windows_test.kama` or the unit tests, and a mutation.
  - `Connection.connect` walks PQconnectPoll: each host, each address, and at each address the encryption sslmode
    allows in its order (`postgres::secure::EncryptionPlan`). What a failure leads to is libpq's: 'N' goes on in
    plaintext on the same socket; a TLS failure or a refusal before authentication tries the next method on a new
    connection, printing libpq's lead again; 57P03 moves to the next host; connect_timeout to the next address;
    anything else ends the connect. A Unix socket is always plaintext.
  - `postgres::secure` (internal) holds TLS: `negotiate.kama` (the plan, the SSLRequest, direct negotiation, the
    post-handshake checks), `setup.kama` (initialize_SSL, step for step, a `TlsConfig` per attempt) and
    `transport.kama` (`TlsTransport`, TLS over ANY `Transport`). `postgres::verifyServerName` is libpq's host-name
    check, with glibc's inet_aton and inet_pton ported for "is this host an address".
  - `Connection.connectWith(dialer:, config:)` takes a `Dialer` and runs the whole procedure over connections it
    opens; `connectOver` treats its one transport as host 0 and makes one attempt.
  - Ports come from the pinned PostgreSQL source, not from memory. The source files are fetched by the
    generators, pinned by SHA256.
- **Notices go to std::log** under the tag `postgres` (WARNING as warn, NOTICE/INFO as info, DEBUG/LOG as
  debug), unless the connection has a `NoticeHandler`. Notices raised during startup always go to the log.
- **I/O is a `Transport`:** non-blocking `read`/`write` and `wait(interest:, timeoutMs:)`, plus `explain(error:)`,
  which words a failure as libpq does for that layer (a plain socket answers None, and `Wire.failure` then words it as
  libpq's socket layer does: `PgError::Lost`, "server closed the connection unexpectedly…" for a peer that hung up, else
  "could not receive data from server: …", "could not send data to server: …" or "select() failed: …").
  - `wait` returns `postgres::Ready`, the package's own type with the shape of the `std::net::Ready` that kama 0.9.718
    removed. A consumer's `Transport` must not break when std's poller changes again, so never put a std poller type
    in the contract.
  - `TcpTransport` is a non-blocking `TcpStream` plus a `Waiter`: its own `std::net::Poller` and a one-event `Events`.
    It registers the socket again only when the interest changes, since each registration is a system call. The
    internal module `postgres::wire` frames messages over any transport, with deadlines.
  - `UnixTransport` is the same for a socket host (a directory, or `@name` on Linux). Its connect is
    non-blocking too, bounded by connect_timeout.
  - `TlsTransport` wraps any `Owned<Transport>` (through `TransportStream`, a `ReliableStream` adapter). It never
    leaves ciphertext queued while the connection waits to read: `write` flushes first, `wait` flushes while it
    waits, and a buffered record is readable at once. The SSLRequest's answer is read on the transport before
    `Wire` exists; bytes after an 'N' reach `Wire.resume`.
  - The integration tests reach the server's socket through a relay of their own (`socket_test.kama`).
    `PGTEST_SOCKDIR` is a short directory under /tmp, made by the runner, since a socket path is at most 103
    bytes on macOS.
- **Connections move between isolates.** A `Connection` is `Sendable`, which means every field must be:
  - Handlers are `Owned<Contract>`, where the contract `implements Sendable`.
  - Never put a `Shared` in a `Connection`; it is a non-atomic count.

- **The pool is two channels** (`src/pool/pool.kama`, `postgres::pool`), with no lock and no atomic.
  - `slots` carries `Slot`s, each `Idle(conn, expires, checked)` or `Empty`. `checked` is when the connection was last
    known to be alive: connected, released, or answering a ping. `permits` holds the capacity no connection has used
    yet, `maxSize` of it at first. Capacity freed later goes into `slots` as `Empty`, never back to `permits`, so a
    waiter blocked on `slots` wakes for it.
  - An acquire that takes an `Empty` first looks, without waiting, for an idle connection behind it (`idleWaiting`), and
    connects only if there is none. Otherwise a FIFO channel undoes every prune and close at once.
  - Every path keeps permits + slots + leases + connects under way (+ what the maintenance holds) equal to `maxSize`. A
    path that puts one slot too many deadlocks a release in `send` on a full channel (a mutation showed it), so a change
    to acquire, release or a maintenance round must keep the count.
  - **The maintenance** (`PoolCore.keepUp`) is an isolate per pool that made the channels:
    - It gets its own `PoolCore` (a fork over `Factories.mint()`, its `Ends` holding the stop channel's receiver).
    - `Pool.upkeep` is a `Maintenance { Isolate worker; Sender<Stop> stop; }`. `stop` is declared last, so it drops
      first, the keeper's `recvTimeout` returns `Closed`, and the `Isolate`'s drop then joins it.
    - It never waits on a channel: the isolate dropping the pool may hold leases while it joins. It only uses `take()`
      and `permit()`.
    - It holds at most one connection while it sends anything.
    - It checks `stopped()` before each ping, close and dial.
    - Its connects are bounded: `Config.boundConnects` (a `friend` setter) gives its copy a connect_timeout of
      acquireTimeout when there is none, or the pool's drop could wait on a connect forever.
    - A round puts the kept idle connections back before the `Empty`s, so an acquire the sweep left waiting wakes for
      a connection, not to connect (a flaky trickle test found it).
    - Pruning is Npgsql's (PoolingDataSource v10.0.3, pinned in the ROADMAP): the median of a window of idle counts,
      not pgxpool's idle time per connection, because the channel is FIFO and leases connections in turn.
  - Every channel call is in `Ends`. A `send` whose item may come back undelivered is `_ = tx.send(item: …);`: the
    discard drops the item (a connection then closes).
  - Only a `Channel` makes new ends for itself, so the pool that made the channels keeps them (`Factories`), and only
    that pool can `share()`. Claim `sender()` and `receiver()` before a `Channel` drops: dropping it closes any side
    nobody claimed.
  - A `PoolShare` keeps its `PoolCore` in a zero-or-one `DynamicArray`, and `Pool.join(share:)` takes a `ref`. So a
    caller's own `Sendable` bundle can hold a share as a field and join it, since nothing moves a field out.
  - The `Pool` and its leases hold a `Shared<Home>`; a lease's destructor gives its connection back through it. So
    neither is `Sendable`; `PoolShare` and `PoolCore` are.
  - A lease keeps its connection in a zero-or-one `DynamicArray`, since a destructor can `pop()` a field but not `give`
    it.
  - `Connection.settle()` is private; `PoolCore` has a `friend` grant for release with the reset off.
  - `Pool.makeWith(connector:)` is the seam: the unit tests' `ScriptConnector` opens each connection over the next
    script, so every message a release sends is checked. Its forks (the maintenance's, a joined pool's) draw on the same
    queue of scripts. `ScriptConnector.pinging` makes `FakeServer.pinged` servers, which answer a ping whenever it
    comes, since the maintenance pings when it will. A `Stall` step makes every later wait take its timeout.

- **Language habits this code base needs, each learned from a compiler error:**
  - A `resource` field is always private.
  - Match a resource payload through a named local and `give`: `Optional<T> x = f(); match (give x) { … }`.
  - `new` goes only in a local initializer: `Owned<H> h = new Impl.make(); this.h = give h;`.
  - A `Shared<T>` is made with `new T.make(...)`.
  - `spawn` takes exactly one bundle argument.
  - Interpolation holes take identifiers only, so bind a call to a local first.
  - Reserved words bite as names: `out`, `base`, `final`, `addr`, `ref`, `in`, `const`. The full list is in
    the kama SPEC under "kama's keywords".
  - A value-producing `match` may only initialize a local or be returned. It cannot be an operand of `&&`, so
    bind it first. A block arm that yields a value ends with `:= expr;`.
  - A value declared outside a loop cannot be given inside it, even right before a `return`: set a flag, leave
    the loop, then give.
  - A field cannot be moved out (`give this.x`). Build values in place, or drain a `DynamicArray` with `pop()`.
  - A `ref` parameter cannot name an `Owned<T>`. Pass the `Owned` by value and hand it back.
  - A parameter cannot have the name of a function in scope (no shadowing): `column::<T>`'s column is `index:`.
    Nor can a match binding have the name of a local (`case Err(error: e)` beside a `Wire e`).
  - A `View` local must be rooted: pass the view as a by-value parameter to a helper instead.
  - A row a loop drops must still be moved: `else { RowValues dropped = give r; }`.
  - `float` is reserved, as every C keyword is; so is `out`.
  - A resource that implements `Copyable<This>` must say its bare hand-off: `Copyable<This>(bare: give)`.
  - A `Result` in statement position is refused: bind it, or discard it with `_ = expr;` (which drops it, and an
    `Undelivered` item with it).
  - `main` is `fn uint8 main()`, the exit status as macOS and Linux keep it.
  - Code that cannot run is refused: nothing may follow a `while (true)` with no `break`, a `panic`, or a `match` whose
    every arm leaves. Delete it; a `panic` arm needs no `return` after it.
  - `Poller.add(fd:, interest:, token:)` and `remove` return `Result`. `wait(events:, timeoutMs:)` fills an `Events`
    the caller owns (`Events.withCapacity`), read with `foreach (Event ev in events)` and matched by token.
  - `string.find` returns `Optional<isize>`.
  - A channel's `tryRecv` and `recvTimeout` are `Result<T, RecvError>`: `Ok(value:)`, or `Err` with `Empty` (none yet)
    or `Closed` (no sender left).
  - Nothing moves a field out of a resource, not even out of a by-value parameter. A type whose contents must be
    handed on keeps them in a zero-or-one `DynamicArray` and `pop()`s them (`PoolShare`).
  - `when` is reserved, as a name too.
  - `DynamicArray.remove` returns `T` and `pop` returns `Optional<T>`.
  - A static function is called with `::` (`Connection::visit(…)`); `.` on a type calls a constructor.
  - A function that must build a resource through a private constructor gets a `friend` grant, or is a `static` of
    the type: a free function in the same file cannot call it.
  - An `IoError` is a value: branch on `e.kind()`, and make one with `IoError.of(kind: IoErrorKind::…)`.
  - A local cannot share a name with a field of its type (`int64 cents = this.cents;` is refused), nor with a
    function in scope.
  - `foreach` needs a `Copyable` element and a collection that is not a temporary. Loop over a resource array by
    index.
  - A contract-typed parameter borrows its argument: pass it without `give`.
  - A value moved on some paths but not others is an error. Move it on every path, or on none.
  - `match` takes no integer-literal patterns; compare with `if`.
  - std's `shuffle` and other mutating helpers take a `View`, from `viewMut()`, not `view()`, which is const.
  - `Result<Unit, E>` is made with `Result::Ok(value: Unit::Unit)`.
  - A path dependency is relative to its manifest; an absolute path is not found.
  - A `match` on a std enum marked `@nonExhaustive` (`std::net::Interest`, `DeErrorKind`) needs `case _:`.
  - A deserialization error is a kind and a place: `r.failWith(kind: DeErrorKind::Malformed)`, then
    `Result::Err(error: DeError.of(kind: r.errorKind()))`.
  - A `type view` holds only values and raw pointers: no `string`, no resource. What it must report (an error) lives on
    the type it views.
  - A mint is nullary and returns the bare view, so it can neither take options nor fail: a method on the view does
    the rest (`setOptions`, `began`).
  - Inside a `borrow` window the host is frozen: reach it through the view (`tx.conn()`). Since a `ref`-returning call
    cannot feed a `ref` parameter, a helper takes the view (`ref Transaction`), not the connection.
  - A type that holds a `PgError` must be `Sendable` if it is held by a `Sendable` one, and so must every payload:
    that is why the error types (and `@kama/tls`'s `TlsError`) declare it.

- **Nothing from the server is trusted.**
  - Every header is checked as libpq checks it, on the header alone (`frame(buf, framing)`, with the rules generated
    from libpq's source into `src/protocol/framing.kama`): a short type over 30000 bytes is lost synchronization, and
    startup accepts only R, E and v, each within libpq's bounds.
  - The buffer grows only as bytes arrive, never to a length a header merely declares.
  - What a server can make a connection hold is bounded (`Limits`, `Config.setLimits`): the bytes held while a write
    waits (`Wire.send`), the parameters (`Connection.nextMessage`, which every read goes through), the notification
    queue (`enqueue`), and a buffered result (`readRows`' `counted`, `collect`, `runBatch`). A reader that buffers a
    new kind of result must count it.
  - Every length is bounded before it is used.
  - Every text field is validated as UTF-8.
  - A malformed message is `PgError::Protocol`, never a panic. The unit tests feed truncated and oversized
    messages to prove it.

- **Publishing** goes through `../kama-registry` (`./ops publish ../kama-postgres/kama.json`) and happens
  only when the user says so, because a version is permanent. `@kama/tls` is published first.
  `kama publish kama.json --dry-run` must list no certificates and none of the agent files.
  - **A release, step by step:**
    1. One commit on main raises `kama.json`'s version and turns the CHANGELOG's `[Unreleased]` into the version.
    2. Push it, on the user's word, and wait for CI to be green on it.
    3. Make an annotated tag `vX.Y.Z` on that commit and push the tag.
    4. The user has the registry publish it.
  - **The registry checks a publish with kama's newest build, not CI's tag.** Run `kama check kama.json` with
    that build (a kama checkout's `out/<platform>/kama`) before calling a release ready. A kama release between steps can need a port first,
    as 0.3.0 did.
