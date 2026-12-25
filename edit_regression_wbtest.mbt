///|
fn annotated_trial() -> Trial raise C3dError {
  let raw = {
    ..sample_trial(),
    header_events: [{ time: 0.0, label: "HS", displayed: true, }],
  }
  let t = read(write(raw, residual_scale=0.5))
  let parameters = t.metadata.parameters.map(p => {
    if p.group == "POINT" && p.name == "DESCRIPTIONS" {
      text_parameter(p.group, p.name, ["left", "right"])
    } else if p.group == "ANALOG" && p.name == "DESCRIPTIONS" {
      text_parameter(p.group, p.name, ["force", "signal"])
    } else if p.group == "ANALOG" && p.name == "UNITS" {
      text_parameter(p.group, p.name, ["N", "mV"])
    } else {
      p
    }
  })
  { ..t, metadata: { ..t.metadata, parameters, }, }
}

///|
test "selection preserves event times and follows channel descriptions and units" {
  let t = annotated_trial()
  assert_eq(t.select(points=t.labels, analog=t.analog_labels), t)
  let a = t.select(points=["R"], analog=["EMG", "Fx"])
  for s in [a, read(write(a, residual_scale=0.5))] {
    assert_eq(s.header_events, t.header_events)
    assert_eq(metadata_strings(s.metadata, "ANALOG", "UNITS"), ["mV", "N"])
    assert_eq(metadata_strings(s.metadata, "ANALOG", "DESCRIPTIONS"), [
      "signal", "force",
    ])
    assert_eq(metadata_strings(s.metadata, "POINT", "DESCRIPTIONS"), ["right"])
    assert_eq(s.frames[0].analog[0], [2.0, 1.0])
  }
}

///|
test "chained edits update derived fields without changing the original" {
  let t = annotated_trial()
  let e = t
    .rename(points=["A", "B"], analog=["X", "Y"])
    .crop(1, 2)
    .convert_units("m")
  for s in [e, read(write(e, residual_scale=0.0005))] {
    assert_eq(metadata_strings(s.metadata, "POINT", "LABELS"), ["A", "B"])
    assert_eq(metadata_strings(s.metadata, "ANALOG", "LABELS"), ["X", "Y"])
    assert_eq(metadata_strings(s.metadata, "POINT", "UNITS"), ["m"])
    assert_eq(counter(s.metadata, "FRAMES", 0.0), 1.0)
    assert_eq(s.header_events.length(), 0)
  }
  assert_eq(metadata_strings(t.metadata, "POINT", "LABELS"), t.labels)
  assert_eq(metadata_strings(t.metadata, "POINT", "UNITS"), ["mm"])
  assert_eq(counter(t.metadata, "FRAMES", 0.0), 2.0)
}

///|
test "partial point labels preserve real names and avoid collisions" {
  let m = {
    groups: [],
    parameters: [text_parameter("POINT", "LABELS", ["POINT_2"])],
  }
  let labels = labels_from(m, "POINT", 3)
  assert_eq(labels[0], "POINT_2")
  assert_eq(labels.length(), 3)
  validate_labels(labels)
  assert_eq(labels_from(m, "POINT", 3), labels)
  let dup = {
    ..m,
    parameters: [text_parameter("POINT", "LABELS", ["L", "L"])],
  }
  assert_true(
    try {
      let _ = labels_from(dup, "POINT", 3)
      false
    } catch {
      _ => true
    },
  )
}

///|
test "inactive optional analog fields are not exported or revalidated" {
  let a = read(write(point_only_trial(), residual_scale=0.5))
  let p = number_parameter("ANALOG", "GAIN", [1.0], false)
  a.metadata.parameters.push({ ..p, data: b"\x00\x00\xc0\x7f", })
  let b = write(a, residual_scale=0.5)
  validate_file(b)
  assert_true(read_metadata(b).find("ANALOG", "GAIN") is None)
  let active = annotated_trial()
  active.metadata.parameters.push({ ..p, data: b"\x00\x00\xc0\x7f", })
  assert_true(
    try {
      let _ = write(active, residual_scale=0.5)
      false
    } catch {
      _ => true
    },
  )
}

///|
test "physical analog values cannot vanish through floating offset cancellation" {
  let a = sample_trial().select(points=[], analog=["Fx"])
  let t = { ..a, frames: [{ points: [], analog: [[0.0005], [0.001]], }], }
  for processor in [84, 85, 86] {
    assert_true(
      try {
        let _ = write(t, processor~, analog_offsets=Some([32767.0]))
        false
      } catch {
        _ => true
      },
    )
    assert_true(read(write(t, processor~)).frames[0].analog[0][0] > 0.0)
    assert_eq(
      read(write(a, processor~, analog_offsets=Some([32767.0]))).frames,
      a.frames,
    )
  }
}

///|
test "JSON rewrite inherits scale unless caller overrides it" {
  let hex = encode_hex(write(sample_trial(), residual_scale=0.5))
  let req = "{\"schema\":\"moonc3d/1\",\"op\":\"rewrite\",\"hex\":\"" +
    hex +
    "\""
  assert_true(process_json(req + "}").contains("result"))
  assert_true(
    try {
      let _ = process_json(req + ",\"residual_scale\":1}")
      false
    } catch {
      _ => true
    },
  )
}

///|
test "integer unit conversion keeps the same tick indices at decimal scales" {
  let t = sample_trial().select(points=["L"], analog=[])
  let p = {
    ..t.frames[0].points[0],
    x: 3000.0,
    y: -3276.8,
    z: 3276.7,
    residual: 25.5,
  }
  let one = { ..t, frames: [{ points: [p], analog: [], }], }
  for processor in [84, 85, 86] {
    let b = write(one, integer=true, processor~, residual_scale=0.1)
    let s = read(b).convert_units("m")
    let out = write(s, integer=true, processor~, residual_scale=0.0001)
    let k = read_header(out).scale
    let q = read_frame(out, 0).points[0]
    assert_eq(q.x, 30000.0 * k)
    assert_eq(q.y, -32768.0 * k)
    assert_eq(q.z, 32767.0 * k)
    assert_eq(q.residual, 255.0 * k)
  }
}

///|
test "invalid derived rates or durations cannot produce misleading timestamps" {
  for point_rate in [0.0, -1.0, 1.0e308, 1.0e-308] {
    let bad = { ..sample_trial(), point_rate, }
    assert_true(
      try {
        bad.validate()
        false
      } catch {
        _ => true
      },
    )
    assert_true(
      try {
        let _ = bad.frame_time(1)
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "explicit larger channel budget continues into edits and exports" {
  let base = sample_trial()
  let p = base.frames[0].points[0]
  let labels = Array::makei(1025, i => "M" + i.to_string())
  let t = {
    ..base,
    labels,
    frames: [{ ..base.frames[0], points: Array::make(1025, p), }],
  }
  let limits = { ..Limits::default(), max_points: 1025, }
  let bytes = write(t, limits~, residual_scale=0.5)
  let a = read(bytes, limits~)
  assert_true(
    try {
      let _ = a.points_csv()
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      let _ = a.points_csv(limits~, max_rows=1024)
      false
    } catch {
      _ => true
    },
  )
  assert_true(a.points_csv(limits~).contains("M1024"))
  assert_true(a.analog_csv(limits~).contains("Fx"))
  assert_eq(a.marker_quality(limits~).length(), 1025)
  assert_eq(a.analog_quality(limits~).length(), 2)
  assert_eq(a.marker_series("M1024", limits~).samples, [p])
  assert_eq(a.analog_series("Fx", limits~).samples, [1.0, 3.0])
  assert_true(a.to_json(limits~).stringify().contains("M1024"))
  let c = a.time_window(0.0, a.duration(), limits~).convert_units("cm", limits~)
  let selected = c.select(points=["M1024"], analog=[], limits~)
  selected.validate()
  assert_eq(selected.labels, ["M1024"])
  assert_true(selected.metadata.find("POINT", "LABELS2") is None)
}

///|
test "wide labels split before signed record length overflows and reorder across segments" {
  let prefix = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  let labels = Array::makei(200, i => prefix + prefix + prefix + i.to_string())
  let a = sample_trial().select(points=["L"], analog=[])
  let f = { ..a.frames[0], points: Array::make(200, a.frames[0].points[0]), }
  let big = { ..a, labels, frames: [f], }
  let b = write(big, residual_scale=0.5)
  validate_file(b)
  let t = read(b)
  assert_eq(t.labels, labels)
  assert_true(t.metadata.find("POINT", "LABELS2") is Some(_))
  let small = t.select(points=[labels[199], labels[0]], analog=[])
  assert_eq(read(write(small, residual_scale=0.5)).labels, [
    labels[199],
    labels[0],
  ])
}

///|
test "float acquisitions preserve packed residual ticks across unit conversion" {
  let a = sample_trial().select(points=["L"], analog=[])
  let p = { ..a.frames[0].points[0], residual: 0.255, }
  let one = { ..a, frames: [{ points: [p], analog: [], }], }
  for processor in [84, 85, 86] {
    let b = write(one, processor~, residual_scale=0.001)
    let s = read(b).convert_units("m")
    let out = write(s, processor~, residual_scale=0.000001)
    assert_eq(
      read_frame(out, 0).points[0].residual,
      255.0 * read_header(out).scale.abs(),
    )
    let bad = {
      ..s,
      frames: [{ points: [{ ..p, residual: 0.0002545, }], analog: [], }],
    }
    assert_true(
      try {
        let _ = write(bad, processor~, residual_scale=0.000001)
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "nonzero point and analog samples cannot silently underflow to float zero" {
  let t = sample_trial().select(points=["L"], analog=["Fx"])
  let f = t.frames[0]
  let tiny_point = { ..f, points: [{ ..f.points[0], x: 1.0e-50, }], }
  let tiny_sample = { ..f, analog: [[1.0e-50], [0.0]], }
  for processor in [84, 85, 86] {
    for frame in [tiny_point, tiny_sample] {
      let a = { ..t, frames: [frame], }
      assert_true(
        try {
          let _ = write(a, processor~, residual_scale=0.5)
          false
        } catch {
          _ => true
        },
      )
    }
    let tiny = { ..t, frames: [{ ..f, analog: [[1.0e-310], [0.0]], }], }
    assert_true(
      try {
        let _ = write(
          tiny,
          processor~,
          residual_scale=0.5,
          analog_scales=Some([1.0e25]),
        )
        false
      } catch {
        _ => true
      },
    )
  }
}
