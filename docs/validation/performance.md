# Performance validation

**Status:** bench entry points exist; recorded timings and dictionary residency samples are host-local, not SLA claims.

## Budgets (targets, not guarantees)

| Metric | Target (aspirational) | Measured |
| --- | --- | --- |
| Key → candidates IPC+engine (p95) | < 10ms | not measured end-to-end |
| Frame encode/decode overhead | TBD | sample on M1 Pro: ~65 ns/op (`BenchmarkWriteReadFrame`) |
| Pinyin decode (fixture) | TBD | sample: `nihao` ~2082 ns/op; `shijie` ~1599 ns/op |
| Ranking fast path | TBD | sample: ~1557 ns/op (`BenchmarkRankingFastPath`) |
| PersonalModel.Score (trained) | TBD | sample M1 Pro: ~827.5 ns/op, 112 B/op (`BenchmarkPersonalScore`) |
| FusedRanker (3 cands) | TBD | sample M1 Pro: ~5421 ns/op, 1296 B/op (`BenchmarkFusedRanker`) |
| Personal eval est_model_bytes (fixture) | TBD | Fast 0; UserFreq 48; SGD 464 (21 weights); UserFreq+SGD 320 |
| Personal eval heap_alloc_b (fixture) | TBD | ~224–239 KiB after GC (`runtime.MemStats.HeapAlloc`) |
| Daemon RSS after dict load | closer to on-disk `.tsdict` than 10× Go expansion | pre-opt live `tsimed` RSS ≈516 MiB; post-opt LoadFile HeapAlloc Δ ≈34.7 MiB (see below) |
| Dict LoadFile HeapAlloc (full rime-ice) | ≪ prior ~418 MiB eager expansion | after compact mmap runtime: ≈34.7 MiB |

## Dictionary residency (rime-ice.tsdict)

Same compiled index: ≈43 MiB on disk, `entry_count=1910826`.

| Stage | Method | Result |
| --- | --- | --- |
| Before (eager `[]Entry` + `map[string][]int`) | `LoadFile` then `runtime.GC` + `MemStats` | HeapAlloc Δ ≈ **418.0 MiB**; live `tsimed` RSS ≈ **516 MiB** |
| After (mmap bytes + `entryOff` / sorted `keyBlob` / `postings`) | same probe on compact runtime | HeapAlloc Δ ≈ **34.7 MiB**; `compact=true`; approximate index bytes ≈7.3 MiB offsets + ≈12.9 MiB keys + ≈7.3 MiB postings |

Notes:

- mmap file pages are outside Go `HeapAlloc`; compare HeapAlloc for Go-owned structures, and process RSS after shipping a rebuilt daemon for end-to-end residency.
- Load still builds a temporary grouping map that is discarded before return; steady-state no longer retains per-entry Go strings.
- Design mirrors SQLite-style sorted key + offset/postings + on-demand decode over a memory-mapped table.

## Capacity / eviction (personalization)

| Resource | Limit | Policy |
| --- | --- | --- |
| SGD sparse weights | `MaxWeights` default 50000 | drop smallest absolute weights |
| Short-term preference cache | capacity 256, TTL 5m | LRU + TTL decay |
| Feedback update queue | capacity 128 | non-blocking drop when full |
| EffectiveContext | window 48 / max 64 Unicode | tail clamp |

## Bench entry commands

```bash
export GOSUMDB=off
go test -bench=BenchmarkWriteReadFrame -benchmem ./internal/ipc
go test -bench=BenchmarkDecode -benchmem ./internal/pinyin
go test -bench=BenchmarkRankingFastPath -benchmem ./tests/performance
go test -bench='BenchmarkPersonalScore|BenchmarkFusedRanker' -benchmem ./internal/ranking
go run ./cmd/tsime-personal-eval
```

Record machine, OS, commit SHA, and full command output before promoting any number into a claim. Fixture eval metrics are not production accuracy.

## Method

- Package benches live next to modules (`*_bench_test.go`) plus `tests/performance`.
- Dictionary residency: temporary `LoadFile` + `runtime.MemStats` probe against full `rime-ice.tsdict` (package test cwd may resolve the installed app Resources copy).
- Re-evaluate FlatBuffers / Cap’n Proto only with comparative benches (see ADR 0001).

## macOS adapter memory

On macOS 27.2.1 (26B131), `vmmap -summary` on the installed 0.1.1 adapter after 3 days 14 hours showed a 721.5 MiB physical footprint and a 962.5 MiB peak. `heap` counted 5,408 `TSInputController` instances, 5,408 candidate views, and 5,408 `NSPanel` instances. The separate `tsimed` process measured 166.3 MiB. The adapter created a window per controller and kept it until controller destruction. Deactivation hid the window and kept any open IPC session and connection.

An isolated AppKit probe compared the pre-fix tree (`bbea3d5`) with the fix on the same host. It retained 300 controllers and ran two activate → type `n` → deactivate cycles per controller, using the native IPC client and a locally built daemon with the stub engine on a private socket. The probe substituted the IMKit base class because IMKit requires a host-provided client proxy. Samples were taken after deactivation.

| Measurement | Before | After |
| --- | ---: | ---: |
| Physical footprint at 1 / 100 / 200 / 300 controllers (MiB) | 11.27 / 17.94 / 65.91 / 112.45 | 11.49 / 13.63 / 14.33 / 14.58 |
| Candidate windows at 300 controllers | 300 | 1 |
| Client session IDs and native client handles at 300 controllers | 300 each | 0 each |
| Daemon Unix descriptors at 300 controllers (including listener) | 301 | 1 |
| Reactivations where typing succeeded with a fresh session | 0 / 300 | 300 / 300 |

The macOS app compiled with `make -C platforms/macos app`. The probe measures adapter-owned resource growth under controlled retention. Installed IMKit typing and multi-day footprint with the fix remain unverified.
