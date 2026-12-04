# Windows collection reader

The port lives on `feat/windows-collection`; the next installer version is
`v0.58.101`. The earlier `v0.58.100` installer does not include this port.

The Windows backend now implements process discovery, exact byte reads, and
committed-region enumeration. It uses Toolhelp snapshots, ReadProcessMemory,
and VirtualQueryEx with owned handles and no process-write privileges.

The shared Mono walker and Elixir collection pipeline remain in use. A
process read handle is scoped to one walk, and Mono bucket arrays are read
in bounded batches with per-bucket fallback. Neither the 500 ms deadline nor
the read-count budget was raised. An exhausted collection walk is reported
as a transient read-budget error. The Elixir reader can make up to three
separate bounded calls, preserving verified discovery anchors. Actual
layout errors still use the existing scanner fallback.

## Validation

The implementation was developed in separate, tested commits:

1. Process discovery, Unicode names, and case-insensitive MTGA matching.
2. Exact reads, invalid inputs, and reads crossing an inaccessible page.
3. Mapped regions, module paths, permissions, and Windows path self-checks.
4. Scoped read handles and batched Mono bucket arrays.
5. Batched class metadata, fallback tests, and serialized shared-cache CI.
6. Explicit budget exhaustion, bounded retries, and Windows Elixir validation.

Native tests ran on Windows and Linux. Three cold Windows reads retrieved
12,500 card entries in 197-202 ms. An isolated Windows Erlang/Elixir test
then loaded the new DLL, called the complete DB-free Reader pipeline, and
passed its collection self-checks three times during Linux compilation. Scry was not started;
no collection snapshot was persisted and no Scry database was opened.

This validates collection acquisition and its wire format. The existing
snapshot/diff, craft attribution, and NetDeck buildability pipelines have
Elixir test coverage; no real wildcard was spent during validation. An
installed-MSI UI check is still separate from these tests.

## Repeat the tests

Run `cargo test --locked --lib -- --test-threads=1` in `native/scry2_collection_reader`. On
Windows this includes native process, memory, and mapping tests. CI runs
that command on both Windows and Linux. The discovery-cache tests share
process-global state, so they run serially.

With MTGA running and logged in, the optional native test is:

```text
cargo test --release --lib windows::tests::live_mtga_collection_read_only -- --ignored --nocapture --test-threads=1
```

It prints aggregate counts only, not account identifiers or a card list.
It performs no database writes. The test is ignored in normal CI because
it requires a real, logged-in MTGA process.

`test/manual/windows_collection_smoke.exs` checks the Elixir NIF interface.
Run it with a minimal Windows Erlang/Elixir test runtime, a temporary
`scry_2` application directory containing the current NIF wrapper and DLL,
and ExUnit on the code path. Set `SCRY2_SMOKE_APP_DIR` to that temporary
application directory. Do not start the Scry application or use a release
boot script that starts it; the test asserts that Scry is not running.

MTGA must be accessible to the reader's Windows user. Failure to acquire a
read handle is reported through the existing permission-error contract.
