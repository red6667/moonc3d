///|
fn grid_trial(scale : Double) -> Trial raise C3dError {
  let t = sample_trial().select(points=["L"], analog=[])
  let p : Point = {
    x: 30000.0 * scale,
    y: -32768.0 * scale,
    z: 32767.0 * scale,
    residual: 255.0 * scale,
    cameras: 3,
  }
  { ..t, frames: [{ points: [p], analog: [], }], }
}

///|
test "direct and chained unit conversions preserve original integer ticks" {
  for processor in [84, 85, 86] {
    for k in [0.007, 0.025, 0.1, 0.333, 0.714] {
      let input = write(
        grid_trial(k),
        processor~,
        integer=true,
        residual_scale=k,
      )
      let t = read(input)
      let direct = t.convert_units("m")
      let via = t.convert_units("cm").convert_units("m")
      for
        trial in [
          direct,
          via,
          via.convert_units("mm").convert_units("cm").convert_units("m"),
        ] {
        for scale in [k / 1000.0, scalar(trial.metadata, "POINT", "SCALE", 0.0)] {
          let out = write(trial, processor~, integer=true, residual_scale=scale)
          validate_file(out)
          let s = read_header(out).scale
          let p = read_frame(out, 0).points[0]
          assert_eq(p.x, 30000.0 * s)
          assert_eq(p.y, -32768.0 * s)
          assert_eq(p.z, 32767.0 * s)
          assert_eq(p.residual, 255.0 * s)
        }
      }
    }
  }
}

///|
test "using the converted metadata scale accepts only real grid points" {
  let t = read(write(grid_trial(0.1), integer=true, residual_scale=0.1)).convert_units(
    "cm",
  )
  let k = scalar(t.metadata, "POINT", "SCALE", 0.0)
  let out = write(t, integer=true, residual_scale=k)
  assert_eq(read_frame(out, 0).points[0].x, 30000.0 * k)
  let f = t.frames[0]
  let p = f.points[0]
  for d in [0.0001, 0.001, 0.1, 0.5] {
    let bad = { ..t, frames: [{ ..f, points: [{ ..p, x: p.x + d * k, }], }], }
    assert_true(
      try {
        let _ = write(bad, integer=true, residual_scale=k)
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "canonical layout parameters keep lock flags across processors" {
  let t = sample_trial()
  for processor in [84, 85, 86] {
    let a = read(write(t, processor~, residual_scale=0.5))
    let m = a.metadata
    let params = m.parameters.map(p => {
      if p.group == "ANALOG" && p.name == "OFFSET" {
        { ..p, locked: true, }
      } else {
        p
      }
    })
    let groups = m.groups.map(g => {
      if g.name == "POINT" {
        { ..g, locked: true, }
      } else {
        g
      }
    })
    let b = { ..a, metadata: { groups, parameters: params, }, }
    let out = read_metadata(write(b, processor~, residual_scale=0.5))
    for
      (group, name) in [
        ("POINT", "USED"),
        ("POINT", "SCALE"),
        ("POINT", "RATE"),
        ("POINT", "DATA_START"),
        ("ANALOG", "USED"),
        ("ANALOG", "RATE"),
      ] {
      assert_true(m.find(group, name).unwrap().locked)
      assert_true(out.find(group, name).unwrap().locked)
    }
    assert_true(out.groups.iter().any(g => g.name == "POINT" && g.locked))
    assert_true(out.find("ANALOG", "OFFSET").unwrap().locked)
    assert_false(out.find("POINT", "LABELS").unwrap().locked)
  }
}

///|
fn mean_trial(values : Array[Double]) -> Trial raise C3dError {
  let t = sample_trial().select(points=["L"], analog=["Fx"])
  {
    ..t,
    analog_per_frame: values.length(),
    frames: [{ ..t.frames[0], analog: values.map(v => [v]), }],
  }
}

///|
test "analog mean survives cancellation before and after C3D round trip" {
  let v = 1152921504606846976.0
  for values in [[v, 1.0, -v], [v, -v, 1.0], [1.0, -v, v], [-v, 1.0, v]] {
    for processor in [84, 85, 86] {
      let b = write(mean_trial(values), processor~, residual_scale=0.5)
      validate_file(b)
      let t = read(b)
      assert_eq(t.analog_series("Fx").samples, values)
      assert_eq(t.analog_quality()[0].mean, 1.0 / 3.0)
    }
  }
}

///|
test "analog averages stay finite across several magnitude bands and overflow" {
  let high = 1.7976931348623157e308
  for a in [[high, high], [high, high, high], [high, high, high, high, high]] {
    assert_eq(mean_trial(a).analog_quality()[0].mean, high)
  }
  let v = 1.0e130
  for
    a in [
      [high, high, 1.0, -high, -high],
      [high, v, 1.0, -v, -high],
      [-high, -high, 1.0, high, high],
    ] {
    assert_eq(mean_trial(a).analog_quality()[0].mean, 0.2)
  }
}

///|
test "decode point rejects overflowing residuals but accepts valid and missing words" {
  for processor in [84, 86] {
    for scale in [1.0e308, -1.0e308] {
      for code in [1, 2, 255, -1] {
        let data : Array[Byte] = []
        if scale > 0.0 {
          for v in [0, 0, 0, code] {
            put_word(data, v, processor)
          }
        } else {
          for v in [0, 0, 0, code] {
            put_float(data, v.to_double(), processor)
          }
        }
        let b = Bytes::from_array(data[:])
        if code > 1 {
          assert_true(
            try {
              let _ = decode_point_record(b, scale, big_endian=processor == 86)
              false
            } catch {
              _ => true
            },
          )
        } else {
          let p = decode_point_record(b, scale, big_endian=processor == 86)
          assert_eq(p.residual, if code < 0 { -1.0 } else { 1.0e308 })
        }
      }
    }
  }
}

///|
test "midpoint scales and exact float grids survive every spatial direction" {
  for
    (from, via, to, ratio) in [
      ("mm", "cm", "m", 0.001),
      ("cm", "mm", "m", 0.01),
      ("m", "mm", "cm", 100.0),
      ("cm", "m", "mm", 10.0),
      ("m", "cm", "mm", 1000.0),
      ("mm", "m", "cm", 0.1),
    ] {
    for k in [0.0087, 0.086, 0.0316, 0.008] {
      let t = { ..grid_trial(k), units: from, }
      let b = write(t, integer=true, residual_scale=k)
      let r = read(b)
      let a = r
        .convert_units(via)
        .convert_units(to)
        .convert_units(from)
        .convert_units(via)
        .convert_units(to)
      let meta = scalar(a.metadata, "POINT", "SCALE", 0.0)
      assert_eq(
        meta,
        scalar(r.convert_units(to).metadata, "POINT", "SCALE", 0.0),
      )
      for s in [k * ratio, meta, read_header(b).scale * ratio] {
        let out = write(a, integer=true, residual_scale=s)
        let p = read_frame(out, 0).points[0]
        assert_eq(p.x, 30000.0 * read_header(out).scale)
      }
    }
  }
}
