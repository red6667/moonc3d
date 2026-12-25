///|
test "unit converted residuals survive float32 scale representation" {
  let t = sample_trial().convert_units("m")
  let r = read(write(t, residual_scale=0.0005))
  assert_true((r.frames[0].points[0].residual - 0.0005).abs() < 0.000000001)
  assert_true(
    try {
      let _ = write(t, residual_scale=0.0)
      false
    } catch {
      _ => true
    },
  )
}

///|
test "independent and optional metadata survive an unedited transcode" {
  let t = sample_trial()
  let custom = number_parameter("CUSTOM", "GAIN", [2.0], false)
  let metadata : Metadata = {
    groups: [
      { id: 3, name: "CUSTOM", description: "independent", locked: false, },
      { id: 4, name: "EVENT", description: "stale", locked: false, },
    ],
    parameters: [
      custom,
      number_parameter("EVENT", "USED", [0.0], true),
      text_parameter("EVENT", "LABELS", ["old"]),
    ],
  }
  let r = read(write({ ..t, metadata, }, residual_scale=0.5))
  assert_eq(r.metadata.find("CUSTOM", "GAIN").unwrap().numbers(), [2.0])
  assert_eq(r.metadata.find("EVENT", "LABELS").unwrap().strings(), ["old"])
  let bad = {
    ..metadata,
    groups: [{ id: 1, name: "point", description: "", locked: false, }],
  }
  assert_true(
    try {
      let _ = write({ ..t, metadata: bad, }, residual_scale=0.5)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      let _ = write(t, residual_scale=0.5, limits={
        ..Limits::default(),
        max_parameters: 1,
      })
      false
    } catch {
      _ => true
    },
  )
}

///|
test "numbered scalar neighbors survive processor changes with their own locks and descriptions" {
  let extras = [
    ("POINT", "RATE2"),
    ("POINT", "SCALE2"),
    ("POINT", "USED3"),
    ("ANALOG", "GEN_SCALE2"),
    ("ANALOG", "RATE2"),
    ("ANALOG", "BITS3"),
  ].map(pair => {
    let (group, name) = pair
    let p = number_parameter(group, name, [1234.0], true)
    { ..p, locked: true, description: "aux", }
  })
  let mut input = calibration_fixture(
    write(sample_trial(), residual_scale=0.5),
    [],
    extras,
  )
  for processor in [86, 85, 84] {
    input = write(read(input), processor~, residual_scale=0.5)
    validate_file(input)
    let metadata = read_metadata(input)
    for p in extras {
      let actual = metadata.find(p.group, p.name).unwrap()
      assert_eq(actual.numbers(), [1234.0])
      assert_true(actual.locked)
      assert_eq(actual.description, "aux")
    }
  }
}

///|
test "POINT:UNITS is a single unit, not a segmented channel array" {
  let t = sample_trial()
  let input = calibration_fixture(write(t, residual_scale=0.5), [], [
    number_parameter("POINT", "UNITS2", [42.0], true),
  ])
  validate_file(input)
  let out = write(read(input), residual_scale=0.5)
  validate_file(out)
  let decoded = read(out)
  assert_eq(decoded.units, t.units)
  assert_eq(decoded.metadata.find("POINT", "UNITS2").unwrap().numbers(), [42.0])
}

///|
test "writers terminate the final record link even for readers that ignore padding" {
  for processor in [84, 85, 86] {
    let bytes = write(sample_trial(), processor~, residual_scale=0.5)
    let m = read_metadata(bytes)
    let tail : Group = {
      id: m.groups.length() + 1,
      name: "TAIL",
      description: "end",
      locked: true,
    }
    for metadata in [m, { ..m, groups: m.groups + [tail], }] {
      let data = metadata_bytes(metadata, processor~)
      let mut pos = 4
      let total = metadata.groups.length() + metadata.parameters.length()
      for i in 0..<total {
        let n = data[pos].to_int()
        assert_true(n != 0 && data[pos + 1] != 0)
        let len = if n > 127 { 256 - n } else { n }
        let link = pos + len + 2
        let a = data[link].to_int()
        let b = data[link + 1].to_int()
        let next = if processor == 86 { a * 256 + b } else { a + b * 256 }
        if i == total - 1 {
          assert_eq(next, 0)
        } else {
          assert_true(next >= 2)
          pos = link + next
        }
      }
    }
    validate_file(bytes)
  }
}

///|
test "parameter identity is a pair even when names contain a separator" {
  let a = number_parameter("VEND", "X:Y", [400.0], true)
  let b = number_parameter("VEND:X", "Y", [401.0], true)
  let metadata : Metadata = {
    groups: [
      { id: 1, name: "VEND", description: "", locked: false, },
      { id: 2, name: "VEND:X", description: "", locked: true, },
    ],
    parameters: [a, { ..b, locked: true, }],
  }
  let t = { ..sample_trial(), metadata, }
  for processor in [84, 85, 86] {
    let bytes = write(t, processor~, residual_scale=0.5)
    validate_file(bytes)
    let decoded = read(bytes).metadata
    let x = decoded.find("VEND", "X:Y").unwrap()
    let y = decoded.find("VEND:X", "Y").unwrap()
    assert_eq(x.numbers(), [400.0])
    assert_eq(y.numbers(), [401.0])
    assert_true(!x.locked && y.locked)
  }
  let duplicate = { ..metadata, parameters: [a, b, a], }
  assert_true(
    try {
      validate_metadata(duplicate, Limits::default())
      false
    } catch {
      _ => true
    },
  )
}
