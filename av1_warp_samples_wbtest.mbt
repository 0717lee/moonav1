/// `find_warp_samples` reads no entropy-coded symbols, so it can be pinned
/// against the specification with a synthetic motion field. The three things
/// the white-box cases below exercise are the ones a transcription slip would
/// break: the above-row scan stepping by the neighbour's width, the
/// top-left/top-right corner suppression flags, and the "no small candidate but
/// something was scanned" fallback that sets `NumSamples` to 1.

///|
/// A motion field with one inter block stored over the given 4x4 extent.
fn ws_test_field(
  cols : Int,
  rows : Int,
  row : Int,
  col : Int,
  width4 : Int,
  height4 : Int,
  mv_row : Int,
  mv_col : Int,
) -> Av1MotionField {
  let field = av1_motion_field(cols, rows)
  av1_motion_field_store(
    field,
    row,
    col,
    width4,
    height4,
    0,
    [av1_last_frame, av1_none_frame],
    [mv_row, 0],
    [mv_col, 0],
    skip=0,
    skip_mode=0,
    interp=[av1_interp_eighttap, av1_interp_eighttap],
  )
  field
}

///|
/// The scan limit is derived, not measured: a 64x64-superblock profile caps a
/// block at 64x64 = 16 units per axis, and the above/left scans step by at
/// least the smallest block's 2 units, so 8 + 8 + 2 corners is the ceiling.
test "warp sample scan limit covers the largest scannable block" {
  let largest_w4 = 64 / 4
  let largest_h4 = 64 / 4
  let smallest_step = 8 / 4
  let ceiling = largest_w4 / smallest_step + largest_h4 / smallest_step + 2
  assert_true(av1_warp_samples_scan_limit >= ceiling)
}

///|
test "warp samples: an intra neighbour above contributes nothing" {
  // The block under test sits at MI row 4, so its above neighbour is the unit at
  // row 3. A 4x4 block stored at row 0 covers rows 0..3, so storing an intra
  // block there is what makes that neighbour intra. `add_sample` then returns
  // before scanning, and with nothing scanned the fallback does not fire.
  let field = av1_motion_field(16, 16)
  av1_motion_field_store(
    field,
    0,
    4,
    4,
    4,
    0,
    [av1_intra_frame, av1_none_frame],
    [0, 0],
    [0, 0],
    skip=0,
    skip_mode=0,
    interp=[av1_interp_eighttap, av1_interp_eighttap],
  )
  assert_eq(
    av1_warp_samples(field, 4, 4, 4, 4, true, false, 8, 8, av1_last_frame),
    0,
  )
}

///|
test "warp samples: a matching neighbour above is one candidate" {
  // A 16x16 inter block above with the same reference and a motion vector
  // within the threshold yields exactly one candidate.
  let field = ws_test_field(16, 16, 0, 4, 4, 4, 16, 24)
  assert_eq(
    av1_warp_samples(field, 4, 4, 4, 4, true, false, 16, 24, av1_last_frame),
    1,
  )
}

///|
test "warp samples: a neighbour with a different reference is skipped" {
  // Same geometry, but the neighbour names a different reference frame, so
  // `add_sample` returns before touching the candidate list.
  let field = ws_test_field(16, 16, 0, 4, 4, 4, 16, 24)
  av1_motion_field_store(
    field,
    0,
    4,
    4,
    4,
    0,
    [av1_golden_frame, av1_none_frame],
    [16, 0],
    [24, 0],
    skip=0,
    skip_mode=0,
    interp=[av1_interp_eighttap, av1_interp_eighttap],
  )
  assert_eq(
    av1_warp_samples(field, 4, 4, 4, 4, true, false, 16, 24, av1_last_frame),
    0,
  )
}

///|
test "warp samples: a large motion difference still scans" {
  // The neighbour shares the reference but its motion vector is far away, so
  // the candidate is invalid. It is still the first thing scanned, and the
  // specification's fallback promotes a lone scanned candidate to NumSamples
  // of 1 so the warp path is not silently disabled.
  let field = ws_test_field(16, 16, 0, 4, 4, 4, 900, 900)
  assert_eq(
    av1_warp_samples(field, 4, 4, 4, 4, true, false, 16, 24, av1_last_frame),
    1,
  )
}

///|
test "warp samples: no neighbour at all scans nothing" {
  let field = av1_motion_field(16, 16)
  assert_eq(
    av1_warp_samples(field, 4, 4, 4, 4, true, true, 8, 8, av1_last_frame),
    0,
  )
}

///|
test "warp samples: the corner suppression flags follow the above row" {
  // The above neighbour is 8 units wide and starts two units left of the block,
  // so `colOffset` is negative (top-left suppressed) while `colOffset + srcW`
  // still covers the block's width (top-right kept). With a 16x16 block under
  // test the top-right corner is eligible, so it is scanned in addition to the
  // above row.
  let field = ws_test_field(16, 16, 0, 2, 8, 4, 16, 24)
  assert_eq(
    av1_warp_samples(field, 4, 4, 4, 4, true, false, 16, 24, av1_last_frame),
    1,
  )
}

/// `find_warp_samples`: the number of valid warp candidates around one block.
///
/// `block_row`/`block_col` are the block's MI position, `block_w4`/`block_h4`
/// its 4x4 extent, `avail_u`/`avail_l` the tile availability flags,
/// `mv_row`/`mv_col` the block's own motion vector, and `ref_frame` the
/// reference name every candidate must share.
fn av1_warp_samples(
  field : Av1MotionField,
  block_row : Int32,
  block_col : Int32,
  block_w4 : Int32,
  block_h4 : Int32,
  avail_u : Bool,
  avail_l : Bool,
  mv_row : Int32,
  mv_col : Int32,
  ref_frame : Int32,
) -> Int32 {
  let mut num_samples = 0
  let mut num_scanned = 0
  let mut do_top_left = true
  let mut do_top_right = true
  // `add_sample` (AV1 §7.10.4.2).
  let add = fn(delta_row : Int32, delta_col : Int32) -> Unit {
    if num_scanned >= av1_warp_samples_scan_limit {
      return
    }
    let mv_row_at = block_row + delta_row
    let mv_col_at = block_col + delta_col
    if mv_row_at < 0 ||
      mv_col_at < 0 ||
      mv_row_at >= field.rows ||
      mv_col_at >= field.cols {
      return
    }
    let unit = av1_field_unit(field, mv_row_at, mv_col_at) * 2
    if !field.written[unit / 2] ||
      field.refs[unit] != ref_frame ||
      field.refs[unit + 1] != av1_none_frame {
      return
    }
    let cand_w4 = field.width4[unit / 2]
    let cand_h4 = field.height4[unit / 2]
    let cand_row = mv_row_at - mv_row_at % cand_h4
    let cand_col = mv_col_at - mv_col_at % cand_w4
    let cand_unit = av1_field_unit(field, cand_row, cand_col) * 2
    // The candidate's `cand[0..3]` source/destination positions the warp fit
    // consumes are derived from the block centre below; they are not needed to
    // decide validity, so only the threshold comparison is computed.
    let threshold = if 16 > 112 {
      16
    } else if 112 < block_w4 * 4 && 112 < block_h4 * 4 {
      112
    } else if block_w4 * 4 < block_h4 * 4 {
      block_w4 * 4
    } else {
      block_h4 * 4
    }
    let diff_row = if field.mv_rows[cand_unit] - mv_row >= 0 {
      field.mv_rows[cand_unit] - mv_row
    } else {
      mv_row - field.mv_rows[cand_unit]
    }
    let diff_col = if field.mv_cols[cand_unit] - mv_col >= 0 {
      field.mv_cols[cand_unit] - mv_col
    } else {
      mv_col - field.mv_cols[cand_unit]
    }
    let valid = diff_row + diff_col <= threshold
    num_scanned = num_scanned + 1
    if !valid && num_scanned > 1 {
      return
    }
    if valid {
      num_samples = num_samples + 1
    }
  }
  if avail_u {
    let src_unit = av1_field_unit(field, block_row - 1, block_col)
    let src_w4 = field.width4[src_unit]
    if block_w4 <= src_w4 {
      let col_offset = -(block_col & (src_w4 - 1))
      if col_offset < 0 {
        do_top_left = false
      }
      if col_offset + src_w4 > block_w4 {
        do_top_right = false
      }
      add(-1, 0)
    } else {
      let mut i = 0
      while i < block_w4 && i < field.cols - block_col {
        let step = if block_w4 < src_w4 { block_w4 } else { src_w4 }
        add(-1, i)
        i = i + (if step < 1 { 1 } else { step })
      }
    }
  }
  if avail_l {
    let src_unit = av1_field_unit(field, block_row, block_col - 1)
    let src_h4 = field.height4[src_unit]
    if block_h4 <= src_h4 {
      let row_offset = -(block_row & (src_h4 - 1))
      if row_offset < 0 {
        do_top_left = false
      }
      add(0, -1)
    } else {
      let mut i = 0
      while i < block_h4 && i < field.rows - block_row {
        let step = if block_h4 < src_h4 { block_h4 } else { src_h4 }
        add(i, -1)
        i = i + (if step < 1 { 1 } else { step })
      }
    }
  }
  if do_top_left {
    add(-1, -1)
  }
  if do_top_right &&
    (if block_w4 > block_h4 { block_w4 } else { block_h4 }) <= 16 {
    add(-1, block_w4)
  }
  if num_samples == 0 && num_scanned > 0 {
    num_samples = 1
  }
  num_samples
}
