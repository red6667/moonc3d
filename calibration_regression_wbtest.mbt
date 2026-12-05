// Independently specified expectations: c3d.org ANALOG:SCALE, GEN_SCALE,
// OFFSET and USED. A writer's default options are not reader calibration.

///|
fn calibration_fixture(
  bytes : Bytes,
  remove : Array[String],
  replace : Array[Parameter],
  subframes~ : Int32? = None,
) -> Bytes raise C3dError {
  let h = read_header(bytes)
  let m = read_metadata(bytes)
  let parameters = m.parameters.filter(p => {
    p.group != "ANALOG" ||
    (!remove.contains(p.name) && !replace.iter().any(q => q.name == p.name))
  })
  for p in replace {
    parameters.push(p)
  }
  let preliminary = metadata_bytes({ ..m, parameters, }, processor=h.processor)
  let data_block = h.data_block.max(
    h.parameter_block + preliminary.length() / 512,
  )
  let adjusted = parameters.map(p => {
    if p.group == "POINT" && p.name == "DATA_START" {
      number_parameter(
        "POINT",
        "DATA_START",
        [data_block.to_double()],
        true,
        processor=h.processor,
      )
    } else {
      p
    }
  })
  let metadata = metadata_bytes(
    { ..m, parameters: adjusted, },
    processor=h.processor,
  )
  let start = (h.parameter_block - 1) * 512
  let old_end = (h.data_block - 1) * 512
  let end = (data_block - 1) * 512
  let out = Array::makei(end + bytes.length() - old_end, i => {
    if i < start {
      bytes[i]
    } else {
      0
    }
  })
  for i in 0..<metadata.length() {
    out[start + i] = metadata[i]
  }
  for i in 0..<(bytes.length() - old_end) {
    out[end + i] = bytes[old_end + i]
  }
  let data_word = []
  put_word(data_word, data_block, h.processor)
  out[16] = data_word[0]
  out[17] = data_word[1]
  match subframes {
    None => ()
    Some(n) => {
      let words = []
      put_word(words, n, h.processor)
      out[18] = words[0]
      out[19] = words[1]
    }
  }
  Bytes::from_array(out[:])
}

///|
fn assert_calibration_rejected(bytes : Bytes) -> Unit raise {
  assert_true(
    try {
      let _ = inspect(bytes)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      let _ = read(bytes)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      let _ = read_frame(bytes, 0)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      validate_file(bytes)
      false
    } catch {
      _ => true
    },
  )
  for op in ["read", "points_csv", "analog_csv", "rewrite"] {
    let request = Json::object({
      "schema": Json::string("moonc3d/1"),
      "op": Json::string(op),
      "hex": Json::string(encode_hex(bytes)),
      "residual_scale": Json::number(0.25),
    }).stringify()
    assert_true(
      try {
        let _ = process_json(request)
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
fn point_only_trial() -> Trial {
  let t = sample_trial()
  {
    ..t,
    analog_labels: [],
    analog_per_frame: 0,
    frames: t.frames.map(f => { ..f, analog: [], }),
  }
}

///|
test "active analog channels never silently default missing calibration" {
  for processor in [84, 85, 86] {
    for integer in [false, true] {
      let b = write(
        sample_trial(),
        residual_scale=0.25,
        processor~,
        integer~,
        analog_scales=Some([0.5, -2.0]),
        analog_offsets=Some([100.0, -20.0]),
      )
      for name in ["GEN_SCALE", "SCALE", "OFFSET"] {
        assert_calibration_rejected(calibration_fixture(b, [name], []))
      }
    }
  }
}

///|
test "active analog calibration requires complete nonempty correctly typed values" {
  let b = write(sample_trial(), residual_scale=0.5)
  for name in ["SCALE", "OFFSET"] {
    for values in [[], [1.0]] {
      assert_calibration_rejected(
        calibration_fixture(b, [], [
          number_parameter("ANALOG", name, values, name == "OFFSET"),
        ]),
      )
    }
  }
  for
    p in [
      number_parameter("ANALOG", "GEN_SCALE", [], false),
      number_parameter("ANALOG", "GEN_SCALE", [1.0, 1.0], false),
      number_parameter("ANALOG", "GEN_SCALE", [1.0], true),
      number_parameter("ANALOG", "SCALE", [1.0, 1.0], true),
      number_parameter("ANALOG", "OFFSET", [0.0, 0.0], false),
      text_parameter("ANALOG", "GEN_SCALE", ["1"]),
    ] {
    assert_calibration_rejected(calibration_fixture(b, [], [p]))
  }
}

///|
test "active analog calibration rejects zero scales but preserves signed calibration" {
  let b = write(
    sample_trial(),
    residual_scale=0.5,
    analog_scales=Some([0.5, -2.0]),
    analog_offsets=Some([100.0, -20.0]),
  )
  for
    p in [
      number_parameter("ANALOG", "GEN_SCALE", [0.0], false),
      number_parameter("ANALOG", "SCALE", [0.5, 0.0], false),
    ] {
    assert_calibration_rejected(calibration_fixture(b, [], [p]))
  }
  let negative = calibration_fixture(b, [], [
    number_parameter("ANALOG", "GEN_SCALE", [-2.0], false),
  ])
  let r = read(negative)
  assert_eq(r.frames[0].analog, [[-2.0, -4.0], [-6.0, -8.0]])
  assert_eq(read(b).frames, sample_trial().frames)
}

///|
test "point only files ignore inactive ANALOG parameters on all processors" {
  for processor in [84, 85, 86] {
    for integer in [false, true] {
      let t = point_only_trial()
      let b = write(t, residual_scale=0.25, processor~, integer~)
      let altered = calibration_fixture(b, [], [
        number_parameter("ANALOG", "RATE", [1000.0], false, processor~),
        number_parameter("ANALOG", "GEN_SCALE", [0.0], false, processor~),
        text_parameter("ANALOG", "FORMAT", ["UNUSED"]),
        text_parameter("ANALOG", "SCALE", ["unused"]),
        text_parameter("ANALOG", "OFFSET", ["unused"]),
        number_parameter("ANALOG", "BITS", [0.0], true, processor~),
        number_parameter("ANALOG", "LABELS", [0.0], true, processor~),
        number_parameter("ANALOG", "DESCRIPTIONS", [0.0], true, processor~),
        number_parameter("ANALOG", "UNITS", [0.0], true, processor~),
      ])
      validate_file(altered)
      assert_eq(inspect(altered).analog_scales, [])
      assert_eq(read(altered).frames, t.frames)
      assert_eq(read_frame(altered, 0), t.frames[0])
      assert_eq(
        read(write(read(altered), residual_scale=0.25)).frames,
        t.frames,
      )
    }
  }
}

///|
test "point only files normalize unused header subframes without phantom samples" {
  let t = point_only_trial()
  let b = calibration_fixture(
    write(t, residual_scale=0.5),
    [],
    [],
    subframes=Some(10),
  )
  assert_eq(read_header(b).analog_per_frame, 10)
  let l = inspect(b)
  assert_eq(l.header.analog_per_frame, 0)
  assert_eq(read(b).analog_per_frame, 0)
  assert_eq(read_frame(b, 0).analog, [])
  assert_eq(read(b).frames, t.frames)
  validate_file(b)
}

///|
test "zero analog channels still reject contradictory counts and structural corruption" {
  let b = write(point_only_trial(), residual_scale=0.5)
  assert_calibration_rejected(
    calibration_fixture(b, [], [number_parameter("ANALOG", "USED", [1.0], true)]),
  )
  let active = write(sample_trial(), residual_scale=0.5)
  assert_calibration_rejected(
    calibration_fixture(active, [], [
      number_parameter("ANALOG", "USED", [0.0], true),
    ]),
  )
  let broken = Array::makei(b.length(), i => b[i])
  broken[514] = 255
  assert_calibration_rejected(Bytes::from_array(broken[:]))
}

///|
test "segmented analog calibration is complete and typed in later segments" {
  let base = sample_trial()
  let t = {
    ..base,
    analog_labels: Array::makei(300, i => "analog_" + i.to_string()),
    analog_per_frame: 1,
    frames: base.frames.map(f => {
      ..f,
      analog: [Array::makei(300, i => i.to_double())],
    }),
  }
  let b = write(t, residual_scale=0.5)
  assert_eq(read(b).frames, t.frames)
  for name in ["SCALE2", "OFFSET2", "SCALE", "OFFSET"] {
    assert_calibration_rejected(calibration_fixture(b, [name], []))
  }
  for
    p in [
      number_parameter("ANALOG", "SCALE2", Array::make(45, 1.0), true),
      number_parameter("ANALOG", "OFFSET2", Array::make(45, 0.0), false),
    ] {
    assert_calibration_rejected(calibration_fixture(b, [], [p]))
  }
}

///|
test "unsigned offsets above signed range retain amplitudes on all processors" {
  let base = sample_trial()
  let t = {
    ..base,
    frames: base.frames.map(f => { ..f, analog: [[-1.0, 2.0], [3.0, -4.0]], }),
  }
  for processor in [84, 85, 86] {
    for integer in [false, true] {
      let b = write(
        t,
        residual_scale=0.25,
        processor~,
        integer~,
        unsigned_analog=true,
        analog_scales=Some([0.5, -2.0]),
        analog_offsets=Some([40000.0, 50000.0]),
      )
      validate_file(b)
      assert_eq(read(b).frames, t.frames)
      assert_eq(inspect(b).analog_offsets, [40000.0, 50000.0])
    }
  }
}

///|
test "zero channel files ignore absent and nonfinite inactive calibration end to end" {
  let t = point_only_trial()
  let b = write(t, residual_scale=0.5)
  let missing = calibration_fixture(
    b,
    [
      "GEN_SCALE", "SCALE", "OFFSET", "RATE", "FORMAT", "BITS", "LABELS", "DESCRIPTIONS",
      "UNITS",
    ],
    [],
  )
  validate_file(missing)
  assert_eq(read(missing).frames, t.frames)
  for processor in [84, 85, 86] {
    let b = write(t, residual_scale=0.5, processor~)
    let a = Array::makei(b.length(), i => b[i])
    let needle = ascii_bytes("GEN_SCALE")
    let mut found = false
    for i in 512..<(b.length() - needle.length() - 8) {
      let mut same = true
      for j in 0..<needle.length() {
        if a[i + j] != needle[j] {
          same = false
        }
      }
      if same {
        let pos = i + needle.length() + 4
        // The canonical GEN_SCALE is scalar float32 (no dimensions).
        assert_eq(a[pos - 2], 4)
        assert_eq(a[pos - 1], 0)
        let invalid : Bytes = if processor == 84 {
          b"\x00\x00\xc0\x7f"
        } else if processor == 86 {
          b"\x7f\xc0\x00\x00"
        } else {
          b"\x00\x80\x00\x00"
        } // VAX reserved operand.
        for j in 0..<4 {
          a[pos + j] = invalid[j]
        }
        found = true
        break
      }
    }
    assert_true(found)
    let unused = Bytes::from_array(a[:])
    validate_file(unused)
    assert_eq(read(unused).frames, t.frames)
    assert_eq(read(write(read(unused), residual_scale=0.5)).frames, t.frames)
  }
}
