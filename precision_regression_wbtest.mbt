///|
test "unit conversion leaves missing coordinates and sentinels untouched" {
  let t = sample_trial()
  let missing = t.frames[0].points[1]
  for unit in ["m", "cm"] {
    let converted = t.convert_units(unit)
    assert_eq(converted.frames[0].points[1], missing)
    assert_eq(converted.frames[0].analog, t.frames[0].analog)
    assert_eq(converted.convert_units("mm").frames[0].points[1], missing)
  }
}

///|
test "independently rounded rates stay synchronous at high subframe counts" {
  let base = sample_trial().select(points=["L"], analog=["Fx"])
  for n in [1000, 2000] {
    let t = {
      ..base,
      point_rate: 59.94,
      analog_per_frame: n,
      frames: [
        { ..base.frames[0], analog: Array::makei(n, i => [i.to_double()]), },
      ],
    }
    for processor in [84, 85, 86] {
      let b = write(t, processor~, residual_scale=0.5)
      validate_file(b)
      let restored = read(b)
      assert_eq(restored.analog_per_frame, n)
      assert_eq(
        restored.analog_series("Fx").samples[n - 1],
        (n - 1).to_double(),
      )
      assert_eq(
        scalar(restored.metadata, "ANALOG", "RATE", 0.0),
        59.94 * n.to_double(),
      )
    }
  }
}

///|
test "integer writing separates scale representation from sample quantization" {
  let t = sample_trial().select(points=["L"], analog=["Fx"])
  let p = { ..t.frames[0].points[0], x: 3276.7, y: -3276.8, z: 1000.0, }
  let frame : Frame = { points: [p], analog: [[3000.0], [-3000.0]], }
  let input = { ..t, frames: [frame], }
  for processor in [84, 85, 86] {
    let b = write(
      input,
      processor~,
      integer=true,
      residual_scale=0.1,
      analog_scales=Some([0.1]),
    )
    let restored = read(b)
    let scale = inspect(b).header.scale
    assert_eq(restored.frames[0].points[0].x, 32767.0 * scale)
    assert_eq(restored.frames[0].points[0].y, -32768.0 * scale)
    assert_eq(restored.frames[0].analog, [[30000.0 * scale], [-30000.0 * scale]])
    for x in [3276.8, -3276.9, 1000.05, 1000.0001] {
      let bad = { ..input, frames: [{ ..frame, points: [{ ..p, x, }], }], }
      assert_true(
        try {
          let _ = write(
            bad,
            processor~,
            integer=true,
            residual_scale=0.1,
            analog_scales=Some([0.1]),
          )
          false
        } catch {
          _ => true
        },
      )
    }
  }
}

///|
test "maximum packed residual survives decimal scale rounding without accepting fractions" {
  let t = sample_trial().select(points=["L"], analog=[])
  for processor in [84, 85, 86] {
    let p = { ..t.frames[0].points[0], residual: 0.1275, }
    let input = { ..t, frames: [{ ..t.frames[0], points: [p], }], }
    let b = write(input, processor~, residual_scale=0.0005)
    assert_eq(
      read(b).frames[0].points[0].residual,
      255.0 * inspect(b).header.scale.abs(),
    )
    for residual in [0.12775, 0.128] {
      let bad = {
        ..input,
        frames: [{ ..t.frames[0], points: [{ ..p, residual, }], }],
      }
      assert_true(
        try {
          let _ = write(bad, processor~, residual_scale=0.0005)
          false
        } catch {
          _ => true
        },
      )
    }
  }
}

///|
test "caller metadata budgets are honored by strict validation and writing" {
  let group : Group = { id: 4, name: "CUSTOM", description: "", locked: false, }
  let params = []
  for i in 0..<4075 {
    params.push(number_parameter("CUSTOM", "P" + i.to_string(), [1.0], true))
  }
  let trial = {
    ..sample_trial(),
    metadata: { groups: [group], parameters: params, },
  }
  let limits = { ..Limits::default(), max_parameters: 4200, }
  let bytes = write(trial, residual_scale=0.5, limits~)
  validate_file(bytes, limits~)
  let m = read_metadata(bytes, limits~)
  assert_true(m.parameters.length() + m.groups.length() > 4096)
  assert_eq(m.find("CUSTOM", "P4074").unwrap().numbers(), [1.0])
  assert_true(
    try {
      validate_file(bytes)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      let _ = write(trial, residual_scale=0.5)
      false
    } catch {
      _ => true
    },
  )
}

///|
test "genuinely inconsistent rates are rejected for high subframe counts" {
  let base = sample_trial().select(points=["L"], analog=["Fx"])
  let t = {
    ..base,
    point_rate: 60.0,
    analog_per_frame: 1000,
    frames: [{ ..base.frames[0], analog: Array::make(1000, [1.0]), }],
  }
  let b = write(t, residual_scale=0.5)
  for rate in [59999.0, 60001.0, 0.0] {
    let bad = calibration_fixture(b, [], [
      number_parameter("ANALOG", "RATE", [rate], false),
    ])
    assert_calibration_rejected(bad)
  }
}
