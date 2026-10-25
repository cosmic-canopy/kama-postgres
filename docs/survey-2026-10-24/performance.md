# Survey, 2026-10-24: this repository at 0.4.0 (fb42423): the hot paths, and a proposed benchmark harness

> An agent's read-only review for the parity triage (docs/ROADMAP.md, "Parity with the peers"). Nothing was built or
> run, so a cost or behaviour marked *(code reading)* is inferred from the source, not measured or tested. Paths are
> relative to this repository at fb42423.

# @kama/postgres hot-path performance review

This was a read-only review: no edits, no builds, no servers touched. The repo has no benchmarks, so every impact figure below is an estimate from reading the code, not a measurement. Paths are relative to `/Users/matt/Documents/kama-postgres/` unless shown absolute. I also read the kama std and runtime in `/Users/matt/Documents/cstar` and `@kama/tls` in `/Users/matt/Documents/kama-tls`.

## 1. Read path

**Framing (`src/wire/wire.kama`)**
- The receive buffer starts at 16 KiB, which is libpq's size (`:99`).
- `fill` reads into all the free space after `end` (`:320`). When a message straddles the end of the buffer, `makeRoom` moves the unread bytes to the front, or doubles the buffer up to the message size (`:366-382`). Growth is O(1) amortized.
- The compaction and growth copies are byte-by-byte loops (`:373`, `:377`), and so is `resume` (`:125`). There is no memmove.
- Once the buffer drains, a buffer that grew past 1 MiB is replaced by a new 16 KiB one (`:389`). Workloads that alternate large results regrow it every time.
- Header checks (`frame`, `src/protocol/backend.kama:36-64`) are O(1) per message and run once. Nothing here is O(n²).

**DataRow decoding (`src/protocol/backend.kama:366-392`)**
- Each row makes 3 heap allocations: `starts` (isize, 8 B per column), `lengths` (int32) and the body.
- `readRest` (`src/protocol/buffer.kama:211-219`) copies the body one `DynamicArray.add` at a time.
- The comment at `:98` says "one allocation per row"; it is actually three.
- `decode` dispatches through a chain of `if`s, and 'D' is about the 10th test (`:189-298`).
- CopyData is copied the same way, one allocation per message (`:211-214`). The server sends one CopyData per row.

**`readRows` (`src/connection.kama:1958-2083`)**
- Every row is decoded into an owned `RowValues` and pushed into a `DynamicArray<RowValues>`, even when `keep=false` (`execute`) drops it right away.
- `textValid` runs UTF-8 validation on every text-format column of every row as it arrives (`:2894-2905`, called at `:2014` and `:579`).
- The `formats` arrays are rebuilt for every query (`:1968-1970`).
- The result is built with `Rows.make(fields: copy this.openFields …)` (`:2079`, and `:2067` per chunk).
- `nextMessage` (`:2672`) adds O(1) work per message. `Limits` accounting is O(1) per row.

**Rows storage (`src/rows.kama`)**
- One `RowValues` resource per row: 3 arrays, about 72 B of headers plus 3 heap blocks.
- `columnIndex` is a linear scan by name (`:34-38`).

**Typed reads (`src/decode.kama`)**
- **`column::<T>`** (`:547-553`) builds a new `CellReader` for every value: `cells`, `elements` and `labels` arrays, the reversal passes in `make` (`:250-265`), and the `asked`/`why` strings.
- **Text values cost two allocations and two validations:**
  - `textCell` calls `utf8Text`, which validates again and allocates (`:81-84`, `src/types/codec.kama:46-49`).
  - `readString` then calls `cellText`, which does `copy t` (`:198-209`, `:444-451`).
- **Integers in text format** (the simple protocol) also go through `utf8Text` (allocate) and then `parse` (`codec.kama:98-107`).
- **Binary uuid, date, timestamp, timestamptz, time, interval and numeric are turned into text and parsed back.** They are formatted as text cells (`decode.kama:160-182`) and `T.deserialize` parses that text. A binary timestamptz goes through `formatPgMicros`, `replace`, `concat("+00")` and then Timestamp's parser (`src/types/datetime.kama:248-253`, `:298-310`).
- **Binary arrays build their text even when nobody asks for it** (`decode.kama:100-113`): every element is formatted (`cellText`), then `formatArray` builds the whole array's text. Reading an `int4[]` into `DynamicArray<int32>` still makes one string per element.
  - `ArrayValues.add` copies element bytes one at a time (`src/types/array.kama:23-28`).
- **bytea** is copied byte-wise again (`appendView`, `codec.kama:199-202`). It is then read through one virtual `readU8` call per byte (`decode.kama:408-417`).
- **`rowAs`, per row:**
  - an O(c²) duplicate-name check (`:561-569`);
  - every label copied (`:572`), and copied again for each `field()` call (`:349`);
  - every column decoded, whether or not `T` reads it;
  - the derived deserializer matches each key with a chain of `kama_string__equals` (`/Users/matt/Documents/cstar/src/kama.cemit.cpp:38045-38064`), so matching is O(c·f) per row.

## 2. Write path

**Message builders**
- Every message with a string allocates a scratch `MessageWriter body` and copies twice: into the body, then into the outbox. This covers Parse, Bind, Execute, Describe, Query and CopyFail (`src/protocol/frontend.kama:63, 122, 133, 155, 196, 207, 223`).
- `putBytes` is a byte loop (`buffer.kama:136-139`), and `putCString` scans for NUL before copying (`:143-148`).
- Std already has `DynamicArray.addAll` (one growth plus one memcpy, `/Users/matt/Documents/cstar/lib/std/collections/dynamic_array.kama:159`). The package never uses it.

**Parameters (`src/query.kama`)**
- `Query.add` allocates a `ParamSerializer` with 3 arrays per parameter. String parameters are copied at `:142`, again in `scalarText` (`:287`), then byte-wise into `BindValues.data` (`frontend.kama:41-47`), then byte-wise into the outbox.
- **Array parameters are O(n²):** `while (…) this.elements.add(item: p.elements.remove(index: 0))` (`:199`). Each `remove(0)` memmoves the rest of the array.
- Array parameters always go as text (`arrayText`, `:367-378`). Uuid, Timestamp and Numeric go as text by design.
- The `pg` tag rebuilds its SQL with repeated `concat` on every call (`:263-278`).

**Sends and round trips**
- Each exchange is one outbox and one `wire.send`, which is one write: Parse+Describe+Sync, or Bind+Execute+Sync (`connection.kama:1847-1861`, `:1916-1956`). The outbox is reused (`clear` keeps its capacity) but never shrinks.
- `TCP_NODELAY` is set (`src/transport.kama:155`).
- Unknown SQL costs 2 round trips (describe first). With `CacheMode::Off` every query costs 2.
  - libpq `PQexecParams`, pgx `QueryExecModeExec` and unprepared Npgsql take 1.
  - tokio-postgres `query` and asyncpg's first run take 2, like this package.

**Statement cache hit (`src/session/cache.kama:48-59`, `connection.kama:1800-1805`)**
- `lookup` hashes the SQL 3 times (`contains`, `getRef`, `getRefMut`). It also removes and re-inserts a `SortedMap` node and copies the SQL into that node (`copy sql`).
- `describe` then calls `entry(sql:)` 3 more times (3 more hashes) and copies the SQL into `cachedSql`.
- That is 6 hashes, 2 SQL copies and a tree remove/insert per execution.
- String hashing is FNV-1a, byte-serial (`/Users/matt/Documents/cstar/lib/std/collections/hasher.kama:3-4`).
- Batches look each item up twice (`:1349` and `:1199`), so 9 hashes per item.

**Column descriptions copied 3–4 times per query**
- From the cache into `Described` (`:1803-1804`), through `withFormat` (`:1925`), and into `Rows.make(copy …)` (`:2079`).
- Prepared statements add `Query.of`'s copy (`query.kama:173-177`) and `describe`'s (`:1795`).
- Each copy is one array plus one string per column.

## 3. I/O layer

**Waits and syscalls**
- Each socket has its own `Poller` (one extra kqueue or epoll fd). Interest is re-registered only when it changes (`src/transport.kama:113-129`).
- On Linux, changing interest costs 2 syscalls: ADD fails, then MOD (`/Users/matt/Documents/cstar/include/kama_os.h:3435-3437`). It happens on Read↔ReadWrite flips when a write blocks.
- `fill` reads before it waits (`wire.kama:312-335`). After a request, the first read almost always returns EAGAIN.
- **A cached query on TCP costs about 4 syscalls:** write, read (EAGAIN), kevent/epoll_wait, read. libpq does send, poll, recv: 3. Follow-up messages already in the buffer cost no syscalls.
- `remainingMs` reads the clock only when a deadline is set. Clock reads are vDSO calls, not syscalls.

**TLS (`src/secure/transport.kama`, `@kama/tls`)**
- The same syscall count, plus copies, because of the memory BIO:
  - in: socket → `scratch` (17 KiB) → ktls in-buffer (memcpy) → Mbed TLS record (memcpy) → decrypt → Wire;
  - out: Mbed TLS → ktls out-buffer (memcpy) → `scratch` (memcpy) → send;
  - `/Users/matt/Documents/kama-tls/csrc/ktls.c:936-982`, `src/stream.kama:403-433`.
- `engine.write` takes at most one record per call, so one send per ≤17 KiB.
- Mbed TLS AES-GCM throughput relative to OpenSSL is unmeasured here.

## 4. Pipelining and batching

- `runBatch` (`connection.kama:1268-1338`):
  - one describe round trip for SQL the cache doesn't know;
  - every query queued into the outbox, flushed only once 64 KiB is queued (`PIPELINE_FLUSH`, `:2776`);
  - one Sync, then one read loop.
- **`getResult` is O(N²):** `this.queue.remove(index: 0)` (`:1130`) memmoves the remaining `PipelineCommand`s, about 100 B each. A 10k-item batch moves roughly 5 GB, about 0.5 s; 1k items is about 5 ms.
- Per batch item:
  - SQL copied into the `PipelineCommand` (`:1028`) and again into `cachedSql` (`:1164`);
  - columns copied 3 times (`:1041`, `:1158`, `:2079`);
  - `describeBatch` deduplicates with a nested loop, O(N·unique) (`:1350-1351`).
- Without the cache, parameters go as text with their natural OIDs, and results come back as text (`query.kama:227-243`, `connection.kama:1050-1055`).
- **No implicit pipelining.** Every synchronous call waits for its answer, and connections do not multiplex. This matches pgx, not tokio-postgres or Npgsql multiplexing.

## 5. COPY (`connection.kama:1411-1660`)

- `putCopyData` copies byte-wise into the outbox, flushes at 64 KiB, and sends CopyData messages of at most 1 MiB. Those sizes are fine; libpq flushes at 8 KiB.
- After every flush, `copyStillWanted` does a zero-timeout `nextMessage`: read (EAGAIN) plus poll(0), 2 extra syscalls per 64 KiB (`:1609-1633`). libpq only parses input it already has buffered.
- `copyFrom` reads 64 KiB from the source, then copies it again into the outbox.
- `copyTo` gives each row's CopyData (one allocation each) to the sink with `writeAll`. That is one write per row unless the sink buffers, which is the same as pgx and libpq.
- **There is no typed binary COPY from rows** (like pgx `CopyFrom`, Npgsql `BeginBinaryImport`, asyncpg `copy_records_to_table`, tokio-postgres `BinaryCopyInWriter`). Callers have to format text or CSV themselves.

## 6. The pool (`src/pool/pool.kama`)

- **Acquire:** one `tryRecv` (a lock inside std's channel). If the connection was last known alive more than 1 s ago, a ping round trip (an empty query, `:333-347`). That is the same as pgxpool's default `ShouldPing`.
- **Release:** `resetSession` is on by default (`:68`, `:386-405`) and is a full round trip (`connection.kama:952-987`).
  - Once the default `Statements` cache holds a named statement (after the first query), the reset is the long 7-statement form (`src/session/reset.kama:17-26`). It is sent synchronously inside the `Lease` destructor.
  - **pgxpool:** no reset (it closes a connection left in a transaction).
  - **Npgsql:** puts the reset in front of the next command, so no extra round trip.
  - **asyncpg:** pays a round trip on release, like here.
- Channel operations (one send per release, `idleWaiting` up to `maxSize` `tryRecv`s) are minor.

## 7. Bounds and validation

- `Limits` checks, frame checks and the ParameterStatus scans are O(1), or O(params) only on ParameterStatus.
- UTF-8 is validated at arrival (`textValid`), validated again on every read (`utf8Text`), and copied again by `readString`. That is 2–3 passes per text byte.
- O(n²) spots:
  - `Query.add` for array parameters (`query.kama:199`);
  - `getResult`'s queue (`:1130`);
  - `rowAs`'s duplicate check per row (`decode.kama:561-569`);
  - `describeBatch`'s deduplication;
  - the `pg` tag's `concat` chain (minor).

## 8. Benchmarks

None. There is no `bench/` and nothing in `tools/`, and grepping for bench, throughput or allocation finds only comments. Nothing measures throughput or allocations. cstar has a containerized cross-language harness with a checksum fairness gate (`/Users/matt/Documents/cstar/bench/README.md`) that would make a good model.

---

## (a) Ranked costs

1. **Byte-at-a-time copy loops (per byte).**
   - Where: `putBytes`/`putCString` (`buffer.kama:136-148`), `readBytes` (`:211-219`), `BindValues.add` (`frontend.kama:41-47`), `appendView` (`codec.kama:199`), `ArrayValues.add` (`array.kama:23-28`), `makeRoom`/`resume` (`wire.kama:119-129`, `:366-382`).
   - Impact: every byte sent or received passes 1–3 of these loops. Each element costs a capacity check, a `mods` bump and an index; it does not vectorize. Roughly 1–2 ns/byte/loop against about 0.1 for memcpy:
     - a 1 MB result: about 2–5 ms of client CPU;
     - a 1 GB COPY: about 1–2 s;
     - a 10 MB bytea read: about 5 passes (around 100 ms).
   - Fix: `addAll(items:)` and memmove. pgx slices the read buffer without copying; libpq makes one memcpy into PGresult blocks.

2. **Three allocations plus a copy per DataRow, and rows kept one by one** (`backend.kama:366-392`).
   - Impact: per row, 3 malloc/free pairs (about 60–120 ns) plus the copy; 10k rows is 30k mallocs.
   - Fix: a libpq-style arena per result (one byte block, plus one int32 offset/length array for all rows), and zero-copy row views for streaming (pgx).

3. **Per-value Deserializer weight and the binary→text→parse detour** (`decode.kama:81-182`, `:547-553`).
   - Impact: 2–6 allocations per value; a timestamp, uuid or numeric read costs about 0.5–1 µs instead of about 10 ns; arrays format every element.
   - Fix:
     - reuse one reader per `Rows`;
     - keep a text cell as a view and allocate once in `readString`;
     - build the array text lazily;
     - add typed cells (micros, 16 bytes) plus a fast path. This needs a kama or std facility: either specializing `column::<T>` for std types, or std's Timestamp/Uuid/Date accepting a number or byte kind from a Deserializer. Until then, non-generic accessors such as `columnTimestamp`.

4. **`rowAs`: O(c²) per row, labels copied twice, string-chain key matching** (`decode.kama:349`, `:561-572`; cemit `:38045`).
   - Impact: for 20 columns, about 190 + 200 string compares and 40 label allocations per row.
   - Fix: check for duplicates once per `Rows`, keep labels once, and resolve column→field slots once per (Rows, T). That needs derive support: a cached `FieldKey::Position` plan, or a borrowed key.

5. **Cache hit: 6 FNV hashes of the SQL, 2 SQL copies, a SortedMap remove/insert** (`cache.kama:48-59`, `connection.kama:1800-1805`).
   - Impact: about 6·len ns, so a 200 B query costs about 1.5 µs and a 4 KB ORM query about 25 µs, comparable to a loopback round trip. Batch items pay this twice.
   - Fix: one lookup that returns a slot; LRU by a generation number stored in the entry (no SQL copy); hash computed once and kept in the `Query`. pgx does one map lookup plus `MoveToFront`.

6. **Column descriptions deep-copied 3–4 times per query** (`connection.kama:1803`, `:1925`, `:2079`; `query.kama:173`).
   - Impact: about 3–4·(c+1) allocations; 20 columns is about 80 allocations, 2–4 µs.
   - Fix: store the binary-format columns once in the cache entry or `Statement`, and give `Rows` one compact copy (all labels in one buffer: 2 allocations).

7. **The pool's default reset costs a round trip and 7 statements per release** (`pool.kama:396`, `reset.kama`).
   - Impact: for one-query-per-lease web traffic, about half the throughput per connection and twice the server's statements.
   - Fix (the production-grade option): write the reset when the connection is released without waiting for it, and read its answer at the next acquire (it will usually be buffered already), or during maintenance. A failure is then still caught before the next user's command, at zero round trips on the critical path. Npgsql gets zero by prepending; pgx gets zero by not resetting.

8. **O(n²) queues.**
   - `getResult` `queue.remove(0)` (`connection.kama:1130`): a 10k batch moves about 5 GB, about 0.5 s.
   - Array parameter `remove(0)` (`query.kama:199`): a 100k-element array would take tens of seconds.
   - Fix: std's `Deque.popFront` (already used for notifications), and `addAll` or swapping the arrays.

9. **Per-item batch and pipeline copies** (`connection.kama:1028`, `:1041`, `:1158`, `:1164`).
   - Impact: about 3 SQL copies, 3 column copies and 9 hashes per item; roughly 2–5 µs per item against about 1 µs for pgx.
   - Fix: refer to the cache slot instead of copying; when the cache is off, send binary for parameters whose OID is stated.

10. **One-shot or uncached SQL costs 2 round trips** (describe first).
    - Impact: +1 RTT per query when the cache is off (PgBouncer transaction mode) and for unique SQL.
    - Fix: an opt-in exec mode that reuses the pipeline's undescribed path: Parse (unnamed) + Bind + Describe portal + Execute + Sync in one write and one round trip. Keep describe-first as the default, as decided.

11. **Scratch writers and double copies per frontend message** (`frontend.kama`).
    - Impact: 2–4 allocations per query, and the SQL copied twice on a miss.
    - Fix: write straight into the outbox, rolling back to a mark on NUL.

12. **Text: validated 2–3 times and copied 2 times** (`connection.kama:2894`, `codec.kama:46`, `decode.kama:448`).
    - Impact: per text byte.
    - Fix: keep the validation at arrival (it is the safety rule), then build strings from already-validated bytes. Std needs a safe "from validated" constructor; the runtime has `kama_string_from_raw`.

13. **Syscalls.**
    - The read before waiting costs +1 syscall per round trip (about 0.5–1 µs, 2–5% of a loopback round trip). Fix: poll first when the buffer is empty after a request, as libpq does.
    - COPY IN's poll after each flush: +2 syscalls per 64 KiB. Fix: check only when `send`'s wait reported the socket readable.
    - The double epoll_ctl on interest changes is a std fix.

14. **TLS memory BIO: +2 memcpys each way and one send per 17 KiB.** Fix: decrypt from and encrypt into ktls's buffers directly (no scratch), and write coalesced ciphertext. This is `@kama/tls` work.

15. **Per-query bookkeeping:** `BindValues` (4 arrays), a `ParamSerializer` per parameter, the `formats` arrays built twice, and the `pg` tag's concat chain. Fix: per-connection scratch that is cleared rather than reallocated.

---

## (b) Benchmark harness proposal

**Layout**
- A `bench/` tree (add it to `publish.exclude`):
  - `bench/kama/`: an executable project with the package as a path dependency;
  - `bench/{go-pgx,rust-tokio-postgres,python-asyncpg,csharp-npgsql,c-libpq}/`;
  - `bench/workloads.json` (SQL, schemas, sizes);
  - `bench/run`, which drives `tools/pg.sh` (postgres:17, one fixed config) and writes `bench/results/<date>.json` plus a report.
- Use cstar's fairness gate: each driver prints a checksum of every value it decoded, and they must all agree.

**Comparators**
- pgx v5 with pgxpool;
- tokio-postgres 0.7 with deadpool;
- asyncpg with uvloop;
- Npgsql (.NET 9);
- libpq 17 in C (`PQexecPrepared` with binary results, pipeline mode, `PQputCopyData`).

Report each driver twice: its default mode and its fastest idiomatic mode, and name the mode. For example: pgx CacheStatement and Exec; Npgsql with and without auto-prepare; tokio-postgres `query` and `query_typed`.

**Workloads**
1. `SELECT 1`: the latency floor.
2. Point select by primary key on `bench_users(id int8 pk, name text, email text, score float8, created timestamptz, active bool)`, 100k rows, decoded into a struct (`rowAs`) and by column.
3. Range selects of 1, 100 and 10k rows.
4. Wide rows (100 columns × 100 rows) and large values (1 MiB and 16 MiB bytea and text).
5. A type mix: uuid, timestamptz, numeric, a 100-element `int4[]`, jsonb.
6. Prepared versus unprepared (a unique `/* n */` comment per call) versus cache off.
7. Bulk insert of 1M rows, five ways: COPY text, typed binary COPY (where the driver has one), batch/pipeline of 1/100/1000-row INSERTs, `unnest($1::int8[], …)`, and plain sequential INSERTs.
8. COPY OUT of 1M rows.
9. The pool with 1, 8, 32, 128 and 256 workers (isolates, goroutines, tasks) over `maxSize` 16, acquiring and releasing per operation, with the reset on and off.
10. A transaction per operation: BEGIN; UPDATE; SELECT; COMMIT.

Run 1, 2, 3 and 9 again over a Unix socket and over TLS 1.3.

**Method**
- Pin the client and the server container to disjoint cores (`--cpuset-cpus`, `taskset`).
- Warm up 2 s, then measure 10 s × 5 runs and report the median run.
- Closed loop for peak throughput. Open loop at a fixed arrival rate (wrk2-style) for latency under load, which avoids coordinated omission.
- Release builds only.
- Use `pg_stat_statements` and `xact_commit` deltas to count server statements and round trips per operation. This exposes hidden pings, resets and describes.
- Use `strace -c -f` (Linux) or `dtruss` (macOS) on a short run to get syscalls per operation.
- Measure server CPU from the container's cgroup `cpu.stat`.

**Metrics**
- ops/s, rows/s, MB/s;
- p50, p90, p99 and p99.9 latency (an HDR-style log-linear histogram);
- client CPU µs per operation (user + sys) and server CPU µs per operation;
- allocations and bytes per operation: Go `runtime.MemStats`, a Rust counting `GlobalAlloc`, .NET `GC.GetAllocatedBytesForCurrentThread`, Python `tracemalloc`, and a malloc-counting `LD_PRELOAD` for libpq;
- syscalls, round trips and peak RSS per operation.

**A client-only replay mode, kama alone**
- `Connection.connectOver` with a `Transport` that serves a recorded byte stream (startup plus N copies of one response) instantly and throws writes away. Record the stream with the integration suite's relay (`socket_test.kama`).
- This gives ns/row and allocations/row with no network noise, so it can run in `tools/test.sh` as a regression gate (for example, at most 1 allocation per DataRow, no re-validation on reads).

**What kama and std need**
- **Timers:** `std::time::monotonicNow`, `Instant` and `Duration` exist, at nanosecond resolution. Enough.
- **Allocation counts:** `@globalAllocator` exists (a resource implementing `GlobalHeap`, `/Users/matt/Documents/cstar/docs/KEYWORDS.md:130`). With `std::concurrent::Atomic<uint64>` counters it could count allocations and bytes, if a `GlobalHeap` can forward to the platform allocator. Verify that first; if it cannot, it is a KAMA_GAPS entry (or ask for a runtime `KAMA_ALLOC_STATS` counter).
- **CPU time:** std has no `getrusage` or thread CPU clock. That is a gap. Meanwhile use an `extern fn getrusage` in the bench program, or `perf stat` / `/usr/bin/time` from outside.
- **Concurrency:** `spawn` isolates, channels as a start barrier, and `Pool.share`/`join`. These exist.
- **Percentiles:** `sortUnstable` exists, or write a small histogram in the bench program.
- **Syscall counts:** external tools only.
- kama 0.9.738's fiber scheduler (`/Users/matt/Documents/cstar/include/kama_sched.h`) may later let one event loop replace the per-connection poller. A tokio-style async comparison would need it.

**Main files:** `src/wire/wire.kama`, `src/protocol/buffer.kama`, `src/protocol/backend.kama`, `src/protocol/frontend.kama`, `src/connection.kama`, `src/decode.kama`, `src/query.kama`, `src/session/cache.kama`, `src/session/reset.kama`, `src/pool/pool.kama`, `src/transport.kama`, `src/secure/transport.kama`, all under `/Users/matt/Documents/kama-postgres/`.
