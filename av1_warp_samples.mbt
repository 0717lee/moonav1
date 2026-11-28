/// `find_warp_samples` (AV1 §7.10.4.1) and its `add_sample` helper
/// (§7.10.4.2), transcribed from `av1spec08.md:1836-1989`.
///
/// The process reads **no entropy-coded symbols**: it only inspects the motion
/// field of already-decoded neighbour blocks. Its output `NumSamples` is what
/// decides, inside `read_motion_mode`, whether a block codes the binary
/// `use_obmc` symbol or the three-symbol `motion_mode` symbol, so a wrong
/// `NumSamples` desynchronises the symbol stream rather than merely picking a
/// worse predictor.
///
/// What is *not* implemented here, and why:
///
/// * The warp **estimation** and warped **prediction** (§7.11.3.5, §7.11.3.8)
///   are absent, so a block that selects LOCALWARP is refused by the caller.
/// * `LEAST_SQUARES_SAMPLES_MAX`, the bound that makes `add_sample` stop
///   scanning, is not stated anywhere in the local specification references.
///   It is a parameter so the scan structure can be tested independently of it;
///   see `av1_warp_samples_scan_limit` for the derived regime in which the
///   bound is inert.

///|
/// The largest block the 64x64-superblock profile can code is 64x64, i.e. 16
/// units of 4x4 per axis. `find_warp_samples` scans at most `w4 / miStep`
/// positions above and `h4 / miStep` to the left, and `miStep` is
/// `Min(w4, srcW)` with the smallest codable block being 8x8 = 2 units, so each
/// axis contributes at most 8. The top-left and top-right corners add two more.
/// A limit of 18 therefore never truncates that profile's scan, which makes the
/// result independent of the unknown `LEAST_SQUARES_SAMPLES_MAX` there.
pub let av1_warp_samples_scan_limit : Int = 18

///|
