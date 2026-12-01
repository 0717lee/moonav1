# Reproducible benchmarks

`scripts/benchmark.py` builds the public consumer and measures steady-state
decode or RGBA16 conversion. Build time, process startup, fixture preparation
and correctness checks are outside the timed section. Each report records the
toolchain, fixture metadata, source, executable, target, sampling policy and
timing boundaries.

```sh
python scripts/benchmark.py --suite api --targets native js wasm-gc --label current --samples 5 --output _build/api-benchmark.json
python scripts/fetch-fixtures.py av1-large-images av1-stream
python scripts/benchmark.py --suite large --targets native js wasm-gc --label large --samples 5 --output _build/large-benchmark.json
python scripts/benchmark.py --suite stream --targets native js wasm-gc --label stream --samples 5 --output _build/stream-benchmark.json
```

The large and stream commands read saved fixture assets through their generators'
`--check` mode. Restore the optional groups with `fetch-fixtures.py` in a clean
checkout; the resulting executables embed the inputs and references, so timed
runs perform no file I/O.

## Measured stages

- `api`: native AVIF decode, RGBA8 decode, RGBA16 decode, native-to-RGBA16
  conversion, and caller-buffer RGBA16 conversion across color, alpha, animation,
  monochrome and HDR fixtures.
- `large`: AV1 and AVIF native/RGBA8/RGBA16 decode plus native-to-RGBA16
  conversion for 512x384 stills; native/RGBA8 video decode and native-to-RGBA16
  conversion for the 640x360 sequence.
- `stream`: AVIF native/RGBA8/RGBA16 decode and native-to-RGBA16 conversion for
  the 12-bit HD still; native/RGBA8 streaming decode, native-to-RGBA16 conversion,
  and show-existing presentation for the 32-frame reordered sequence.

Native-to-RGBA16 conversion stages start from pictures decoded before timing.
They do not include decoding. Correctness-only RGBA8, RGBA16 and converted images
are released before timing; each conversion helper retains only its native input.
RGBA8 and RGBA16 decode stages include the public API's color conversion. There is no public RGBA16 temporal-unit video entry
point, so video suites measure conversion separately rather than labeling a
native stream decode as RGBA16.

## Local baseline, 2026-12-01

Three process samples per target were collected on Windows with the pinned
MoonBit toolchain. Selected medians are below; raw samples, p95 and artifact
hashes are in `_build/api-benchmark-20261201.json`,
`_build/large-benchmark-20261201.json` and
`_build/stream-benchmark-20261201.json`. These are local observations, not a
cross-machine performance claim.

| Operation | native ms | js ms | wasm-gc ms |
|---|---:|---:|---:|
| AV1 8-bit 512x384 native decode | 87.55 | 84.00 | 40.84 |
| AV1 12-bit 512x384 native decode | 162.16 | 178.98 | 91.96 |
| AVIF 12-bit 1280x720 native decode | 679.36 | 739.45 | 316.74 |
| 640x360 10-bit video native decode | 700.23 | 805.78 | 407.51 |
| 320x180 10-bit reordered stream native decode | 1255.75 | 1545.19 | 796.02 |
| AV1 8-bit 512x384 native-to-RGBA16 | 7.96 | 13.61 | 3.99 |
| AVIF 12-bit 1280x720 native-to-RGBA16 | 61.62 | 65.59 | 28.15 |

## Optimization A/B, 2026-12-01

The 0.2.5 working tree was compared with the preserved 0.2.4 baseline using
alternating baseline/candidate processes. Selected median changes:

| Workload | native | JS | wasm-gc |
|---|---:|---:|---:|
| 640x360 10-bit video native decode | -7.5% | +0.8% | -4.0% |
| 320x180 10-bit reordered stream native decode | -4.6% | -5.2% | -4.0% |
| 1280x720 12-bit AVIF native decode | -12.7% | +0.3% | not retested |

Correctness-only runs passed on all three targets before timing. Raw paired
reports are under `_build/perf-candidate-*.json`; the full three-target stream
run timed out during wasm-gc, so wasm-gc was rerun on the reordered case and
native/JS were rerun separately.

## Second-round optimization A/B, 2026-12-01

The next working-tree increment added CDEF block invariants, trusted loop-filter
kernels and stride-aware RGBA8 conversion. Against the preserved first-round
baseline:

| Workload | native | JS | wasm-gc |
|---|---:|---:|---:|
| 640x360 10-bit video native decode | -6.7% | -5.0% | -6.9% |
| 640x360 10-bit video RGBA8 decode | -12.0% | -1.8% | -10.5% |
| 320x180 10-bit reordered stream native decode | -8.6% | -8.3% | -6.3% |
| 1280x720 12-bit AVIF native decode | -7.8% | -14.8% | not retested |

All three targets passed the full 1,645-test suite and large/stream verify-only
runs. Raw paired reports are under `_build/perf-round2-candidate-*.json`.

Focused rechecks revised three outliers: native 8-bit AVIF to RGBA8 measured
-9.9% over 10 alternating samples (the initial +34.9% did not reproduce), JS
8-bit AVIF to RGBA16 measured -8.5% (the initial +8.3% did not reproduce), and
wasm-gc stream-to-RGBA16 conversion measured +4.7% over 10 alternating samples,
down from an initial +21.6%. The latter remains a small regression and is not
hidden by the decode gains.

## Third-round candidate A/B, 2026-12-01

Four additional candidates were tested and reverted. RGBA16 row-local chroma caching regressed wasm-gc stream conversion by 12.0%; the BT.709 opaque fast path regressed it by 5.3%. Tile-local segmentation allocation produced no stable decode win and systematically slowed JS. A specialized equiprobable MSAC boolean path showed mixed, high-variance results with JS/wasm-gc decode medians 6.7%/7.4% slower. No third-round MoonAV1 kernel change is retained; none of the four tested candidates produced a repeatable cross-backend gain on the named workloads. A same-source control run showed paired variation up to 7.8% on native RGBA8 video decode; JS and wasm-gc artifact hashes were identical, while the native rebuild had a different hash. Smaller candidate deltas are therefore not attributable without a larger exercised sample. A temporary zero-output directional-prediction stub changed the exercised 32x32 fixture median from 1,383.8 us to 1,361.6 us (about 1.6%), but the caller still constructed edge arrays and run-to-run standard deviation was 17-22%. A second stub that also skipped caller-side edge construction produced medians of 1,433-1,544 us, so the directional-prediction share remains inconclusive and does not justify a retained change.

## Fourth-round SGR optimization, 2026-12-01

SGR box statistics now use separable horizontal and vertical sliding sums instead of rescanning every `(2r+1)^2` window. The halo, stripe source view, rounding, Int64 products and 3x3 blend are unchanged. A synthetic 256x256 full-frame benchmark across real stripe boundaries measured 2.52-2.56x on native debug and 1.92-1.95x on JS release across 8/10/12-bit planes using ten alternating baseline/candidate process pairs, with identical full-output hashes. The native release microbenchmark hit an MSVC C1001 compiler ICE, so the native figure is explicitly debug-only. Set 0/10, cross-stripe and unsigned-statistic reference tests pass on all three targets. The existing end-to-end restoration fixture exercises Wiener rather than SGR, so no end-to-end percentage is claimed. A byte-equivalent directional-prediction candidate measured 1.003x on the verified 32x32 fixture and was reverted.

## Report fields

`fixtures.cases` records the selected fixture names, geometry, depth where
available, and frame counts. `artifacts` records each built executable and its
identity. `sampling` records the adaptive warmup threshold, batch count,
winsorization, process sample count and p95 method. `timing` records that the
boundary is the benchmark closure, including `bench.keep` anti-optimization
overhead, with embedded input and no I/O, startup, fixture preparation or
correctness checks.

Each `aggregates` row contains the target, operation name, per-process median
samples, `median_us` and `p95_us`. The p95 is the nearest-rank percentile of
those per-process medians; it is not a percentile of the internal batch samples.
Each process still uses `core/bench` adaptive warmup until a trial exceeds
100 ms, 10 batches for `api` or 5 for `large`/`stream`, and 5% winsorization.
`includes_conversion`, `includes_decode` and `includes_io` are recorded per
operation.

## Correctness without timing

All three suites support `--verify-only`. The runner builds release artifacts,
runs the embedded checks, and writes a machine-readable verification report.

```sh
python scripts/benchmark.py --suite api --targets js --verify-only --output _build/api-verify.json
python scripts/benchmark.py --suite large --targets js --case still_8bit_512x384 --verify-only --output _build/large-verify.json
python scripts/benchmark.py --suite stream --targets js --case reorder_10bit_320x180 --verify-only --output _build/stream-verify.json
```

Use `--case` to select a fixture and `--build-only` to preserve artifacts without
timing. `--compare-with` alternates the recorded baseline and current artifacts
on the same selected inputs. Preserve baseline artifacts from an isolated
checkout of the revision being compared.

File-backed pixel verification also measures I/O and reference comparison, so
its elapsed times are not decoder-only benchmarks. `check-stream-memory.py`
consumes an explicit file-verification report via `--artifacts` and records
process memory separately. Stream pending-byte counters describe compressed
input retention and are not process heap limits.
