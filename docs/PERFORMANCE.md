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
