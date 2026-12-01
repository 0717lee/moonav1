///|
struct LargeFixture {
  name : String
  width : Int
  height : Int
  depth : Int
  frames : Int
  primaries : Int
  transfer : Int
  matrix : Int
  full : Bool
  units : Array[Array[Byte]]
  avif : Array[Byte]?
  reference : Array[Int]
}

///|
fn verify_frame(
  frame : @moonav1.Av1NativeFrame,
  fixture : LargeFixture,
  index : Int,
) -> Unit {
  if frame.width != fixture.width ||
    frame.height != fixture.height ||
    frame.bit_depth != fixture.depth ||
    frame.planes.length() != 3 ||
    !frame.subsampling_x ||
    !frame.subsampling_y ||
    frame.full_range != fixture.full ||
    frame.matrix_coefficients != fixture.matrix ||
    frame.color_primaries != fixture.primaries ||
    frame.transfer_characteristics != fixture.transfer {
    println(
      "Metadata \{fixture.name}: \{frame.width}x\{frame.height} depth=\{frame.bit_depth} planes=\{frame.planes.length()} sx=\{frame.subsampling_x} sy=\{frame.subsampling_y} full=\{frame.full_range} cicp=\{frame.color_primaries}/\{frame.transfer_characteristics}/\{frame.matrix_coefficients}",
    )
    abort("Large fixture metadata mismatch: \{fixture.name}, frame \{index}")
  }
  let mut offset = index * fixture.width * fixture.height * 3 / 2
  for p in 0..<3 {
    let plane = frame.planes[p]
    let width = fixture.width >> (if p == 0 { 0 } else { 1 })
    let height = fixture.height >> (if p == 0 { 0 } else { 1 })
    if plane.width != width ||
      plane.height != height ||
      plane.data.length() != width * height {
      abort("Large fixture plane shape mismatch: \{fixture.name}")
    }
    for i in 0..<plane.data.length() {
      if plane.data[i] != fixture.reference[offset + i] {
        abort(
          "Large fixture pixel mismatch: \{fixture.name}, frame \{index}, plane \{p}, sample \{i}: \{plane.data[i]} vs \{fixture.reference[offset + i]}",
        )
      }
    }
    offset = offset + plane.data.length()
  }
}

///|
fn decode_video(fixture : LargeFixture) -> Array[@moonav1.Av1NativeFrame] {
  let decoder = @moonav1.av1_video_decoder()
  let frames = []
  for unit in fixture.units {
    let output = @moonav1.av1_video_decode_temporal_unit_native(decoder, unit).unwrap()
    for frame in output {
      frames.push(frame)
    }
  }
  frames
}

///|
fn decode_video_rgba8(fixture : LargeFixture) -> Array[@moonav1.Image] {
  let decoder = @moonav1.av1_video_decoder()
  let frames = []
  for unit in fixture.units {
    let output = @moonav1.av1_video_decode_temporal_unit(decoder, unit).unwrap()
    for frame in output {
      frames.push(frame)
    }
  }
  frames
}

///|
fn verify_rgba8_shape(image : @moonav1.Image, fixture : LargeFixture) -> Unit {
  if image.width != fixture.width ||
    image.height != fixture.height ||
    image.data.length() != fixture.width * fixture.height * 4 {
    abort("Large fixture RGBA8 shape mismatch: \{fixture.name}")
  }
}

///|
fn verify_rgba16_shape(image : @moonav1.Image16, fixture : LargeFixture) -> Unit {
  if image.width != fixture.width ||
    image.height != fixture.height ||
    image.data.length() != fixture.width * fixture.height * 4 {
    abort("Large fixture RGBA16 shape mismatch: \{fixture.name}")
  }
}

///|
fn verify_rgba16_equal(
  actual : @moonav1.Image16,
  expected : @moonav1.Image16,
  fixture : LargeFixture,
) -> Unit {
  verify_rgba16_shape(actual, fixture)
  verify_rgba16_shape(expected, fixture)
  for i in 0..<expected.data.length() {
    if actual.data[i] != expected.data[i] {
      abort("Large fixture RGBA16 stage mismatch: \{fixture.name}, sample \{i}")
    }
  }
}

///|
fn convert_frames_rgba16(
  frames : Array[@moonav1.Av1NativeFrame],
) -> Array[@moonav1.Image16] {
  let converted = []
  for frame in frames {
    converted.push(frame.to_rgba16().unwrap())
  }
  converted
}

///|
fn verify_video_rgba8(fixture : LargeFixture) -> Unit {
  let frames = decode_video_rgba8(fixture)
  if frames.length() != fixture.frames {
    abort("Large fixture RGBA8 presentation count mismatch: \{fixture.name}")
  }
  for frame in frames {
    verify_rgba8_shape(frame, fixture)
  }
}

///|
fn verify_converted_frames(
  frames : Array[@moonav1.Av1NativeFrame],
  fixture : LargeFixture,
) -> Unit {
  let converted = convert_frames_rgba16(frames)
  if converted.length() != fixture.frames {
    abort("Large fixture converted presentation count mismatch: \{fixture.name}")
  }
  for frame in converted {
    verify_rgba16_shape(frame, fixture)
  }
}

///|
fn verify_fixture(fixture : LargeFixture) -> Unit {
  let frames = decode_video(fixture)
  if frames.length() != fixture.frames {
    abort("Large fixture presentation count mismatch")
  }
  for i in 0..<frames.length() {
    verify_frame(frames[i], fixture, i)
  }
  match fixture.avif {
    Some(bytes) => {
      let image = @moonav1.avif_decode_native(bytes).unwrap()
      if image.alpha is Some(_) || image.premultiplied {
        abort("Unexpected large AVIF alpha")
      }
      verify_frame(image.color, fixture, 0)
      verify_frame(
        @moonav1.av1_decode_native(fixture.units[0]).unwrap(),
        fixture,
        0,
      )
    }
    None => ()
  }
}

///|
fn verify_still_stages(fixture : LargeFixture, bytes : Array[Byte]) -> Unit {
  let av1_native = @moonav1.av1_decode_native(fixture.units[0]).unwrap()
  let av1_rgba8 = @moonav1.av1_decode(fixture.units[0]).unwrap()
  let av1_rgba16 = @moonav1.av1_decode_rgba16(fixture.units[0]).unwrap()
  let av1_converted = av1_native.to_rgba16().unwrap()
  verify_rgba8_shape(av1_rgba8, fixture)
  verify_rgba16_equal(av1_converted, av1_rgba16, fixture)
  let avif_native = @moonav1.avif_decode_native(bytes).unwrap()
  let avif_rgba8 = @moonav1.avif_decode(bytes).unwrap()
  let avif_rgba16 = @moonav1.avif_decode_rgba16(bytes).unwrap()
  let avif_converted = avif_native.to_rgba16().unwrap()
  verify_rgba8_shape(avif_rgba8, fixture)
  verify_rgba16_equal(avif_converted, avif_rgba16, fixture)
}

///|
fn verify_video_stages(fixture : LargeFixture) -> Unit {
  verify_video_rgba8(fixture)
  let native_frames = decode_video(fixture)
  verify_converted_frames(native_frames, fixture)
}

///|
fn benchmark_av1_conversion(bench : @bench.Bench, fixture : LargeFixture) -> Unit {
  let native = @moonav1.av1_decode_native(fixture.units[0]).unwrap()
  bench.bench(name="\{fixture.name}/convert_av1_native_to_rgba16", count=5, () => {
    bench.keep(native.to_rgba16().unwrap())
  })
}

///|
fn benchmark_avif_conversion(
  bench : @bench.Bench,
  fixture : LargeFixture,
  bytes : Array[Byte],
) -> Unit {
  let native = @moonav1.avif_decode_native(bytes).unwrap()
  bench.bench(name="\{fixture.name}/convert_avif_native_to_rgba16", count=5, () => {
    bench.keep(native.to_rgba16().unwrap())
  })
}

///|
fn benchmark_video_conversion(bench : @bench.Bench, fixture : LargeFixture) -> Unit {
  let native_frames = decode_video(fixture)
  bench.bench(name="\{fixture.name}/convert_video_rgba16", count=5, () => {
    bench.keep(convert_frames_rgba16(native_frames))
  })
}

///|
fn main {
  let bench = @bench.Bench()
  let args = @env.args()
  let verify_only = args.contains("--verify-only")
  let fixtures = large_fixtures()
  let has_selection = fixtures.any(fixture => args.contains(fixture.name))
  let mut found = false
  for fixture in fixtures {
    if has_selection && !args.contains(fixture.name) {
      continue
    }
    found = true
    verify_fixture(fixture)
    match fixture.avif {
      Some(bytes) => {
        verify_still_stages(fixture, bytes)
        if verify_only {
          println(
            "Verified \{fixture.name}: \{fixture.frames} frame(s), exact native pixels and RGBA16 stages",
          )
        } else {
          bench.bench(name="\{fixture.name}/decode_av1_native", count=5, () => {
            bench.keep(@moonav1.av1_decode_native(fixture.units[0]).unwrap())
          })
          benchmark_av1_conversion(bench, fixture)
          bench.bench(name="\{fixture.name}/decode_av1_rgba8", count=5, () => {
            bench.keep(@moonav1.av1_decode(fixture.units[0]).unwrap())
          })
          bench.bench(name="\{fixture.name}/decode_av1_rgba16", count=5, () => {
            bench.keep(@moonav1.av1_decode_rgba16(fixture.units[0]).unwrap())
          })
          bench.bench(name="\{fixture.name}/decode_avif_native", count=5, () => {
            bench.keep(@moonav1.avif_decode_native(bytes).unwrap())
          })
          benchmark_avif_conversion(bench, fixture, bytes)
          bench.bench(name="\{fixture.name}/decode_avif_rgba8", count=5, () => {
            bench.keep(@moonav1.avif_decode(bytes).unwrap())
          })
          bench.bench(name="\{fixture.name}/decode_avif_rgba16", count=5, () => {
            bench.keep(@moonav1.avif_decode_rgba16(bytes).unwrap())
          })
        }
      }
      None => {
        verify_video_stages(fixture)
        if verify_only {
          println(
            "Verified \{fixture.name}: \{fixture.frames} frame(s), exact native pixels and RGBA16 conversion",
          )
        } else {
          bench.bench(name="\{fixture.name}/decode_video_native", count=5, () => {
            bench.keep(decode_video(fixture))
          })
          bench.bench(name="\{fixture.name}/decode_video_rgba8", count=5, () => {
            bench.keep(decode_video_rgba8(fixture))
          })
          benchmark_video_conversion(bench, fixture)
        }
      }
    }
  }
  if !found {
    abort("No matching large fixture")
  }
  if !verify_only {
    println(bench.dump_summaries())
  }
}
