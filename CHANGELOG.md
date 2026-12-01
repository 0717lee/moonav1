# Changelog

## 0.2.5 — 2026-12-01

### Performance

- Skip segment-id and delta-LF frame maps when both features are disabled.
- Precompute motion-compensation horizontal tap/clamp plans across intermediate rows.
- Reuse inverse-transform row/column scratch and static cosine, sine and bit-reversal tables.
- Hoist CDEF block invariants and reuse direction-search scratch; skip zero-strength blocks.
- Precompute loop-filter segment thresholds and reuse trusted 14-sample scratch.
- Convert RGBA8 directly from padded planes into output storage without crop copies or per-pixel public setter validation.
- Replace SGR box-window accumulation with separable horizontal/vertical sliding sums and squared sums.

### Validation

- Three-backend `moon check --deny-warn`: 0 warnings; 1645/1645 tests pass on
  native, JavaScript and wasm-gc.
- `moon info` reports no interface drift on all three targets.
- Same-API alternating A/B retained the second-round decode gains and the
  separable SGR statistics improvement; output hashes stayed identical.

## 0.2.4 — 2026-12-01

### Added

- `--verify-only` correctness runs for the `api`, `large` and `stream`
  benchmark suites, building release artifacts and running embedded checks
  without timing.
- Machine-readable benchmark and verification reports with fixture metadata,
  toolchain and source identity, executable hashes, sampling policy, timing
  boundaries, per-process medians and nearest-rank p95.
- Windows extended-length and UNC artifact-path normalization in the benchmark
  runner.

### Changed

- Extend the benchmark harnesses with artifact preservation through
  `--build-only`, alternating baseline/current measurements through
  `--compare-with`, and aggregate median/p95 reporting.
- Document the 2026-12-01 Windows local performance baseline for API,
  512x384 large-image and 640x360/320x180 video workloads. Three process samples
  were collected per target; for example, AV1 8-bit 512x384 native decode
  medians are 87.55/84.00/40.84 ms on native/JavaScript/wasm-gc. These are local
  observations, not cross-machine claims; see [performance](docs/PERFORMANCE.md).
- No decoding-core or public interface changes; this release updates
  benchmarking, reporting and documentation only.

### Validation

- Three-backend `moon check --deny-warn`: 0 warnings; 1645/1645 tests pass on
  native, JavaScript and wasm-gc.
- `moon info` reports no interface drift on all three targets.

## 0.2.3 — 2026-11-28

### Changed

- Resolve every `moon check --deny-warn` diagnostic: drop the 35 duplicated
  default CDF tables (the `*_cdfs()` factories remain the single source), move
  white-box-only reference helpers into `_wbtest.mbt`, and qualify black-box
  test imports with `@moonav1`.
- No public interface changes on native, JavaScript or wasm-gc.

### Validation

- Three-backend `moon check --deny-warn`: 0 warnings; 1645/1645 tests pass on
  native, JavaScript and wasm-gc.
- `moon info` reports no interface drift on all three targets.

## 0.2.2 — 2026-11-26

### Changed

- Upgrade CI and development to the official MoonBit `1.0.0-rc1+3c0520448` toolchain (`moon` / `moonrun 0.1.20261126`).
- No source changes required: 1645/1645 tests pass on native, JavaScript and wasm-gc, and `moon info` reports no interface drift on all three targets.

## 0.2.1 — 2026-11-18

### Changed

- Upgrade CI and development to the current official MoonBit toolchain `0.10.20+65efd5b93`.
- Migrate `} derive(...)` to `#derive(...)` and regenerate the committed public interface.
- Add CI status and Mooncakes documentation links to the README.

### Validation

- Three-backend check/build/test: 1645/1645 on native, JavaScript and wasm-gc.
- `moon info` interface drift check passes on all three targets.
- Public API examples (`examples/decode`, `native_pixels`, `extensions`, `containers`, `color_video`) run in CI.
