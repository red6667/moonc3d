// Edits never mutate the original metadata. DATA_START is a property of a
// particular serialization, not a promise about the next parameter section.

///|
fn edited_metadata(
  m : Metadata,
  channels~ : Bool = false,
  timing~ : Bool = false,
  geometry~ : Bool = false,
) -> Metadata {
  let drop : Array[String] = []
  if timing {
    drop.push("EVENT")
    drop.push("TRIAL")
  }
  if channels || timing {
    drop.push("ANALYSIS")
  }
  if channels || timing || geometry {
    drop.push("FORCE_PLATFORM")
  }
  {
    groups: m.groups.filter(g => !drop.contains(g.name)),
    parameters: m.parameters.filter(p => {
      !drop.contains(p.group) && !(p.group == "POINT" && p.name == "DATA_START")
    }),
  }
}

///|
fn selected_metadata(
  t : Trial,
  points : Array[String],
  pi : Array[Int32],
  analog : Array[String],
  ai : Array[Int32],
) -> Metadata raise C3dError {
  if points == t.labels && analog == t.analog_labels {
    return t.metadata
  }
  let m = edited_metadata(t.metadata, channels=true)
  let out = m.parameters.filter(p => {
    if p.group == "POINT" && points != t.labels {
      ["RATE", "SCALE", "UNITS", "FRAMES", "LONG_FRAMES"].contains(p.name)
    } else if p.group == "ANALOG" && analog != t.analog_labels {
      // Samples are already calibrated. Never attach old raw channel gains
      // or offsets to a different order of physical samples.
      p.name == "RATE" && ai.length() > 0
    } else {
      true
    }
  })
  for
    (group, labels, indices, old) in [
      ("POINT", points, pi, t.labels),
      ("ANALOG", analog, ai, t.analog_labels),
    ] {
    if labels == old || !m.groups.iter().any(g => g.name == group) {
      continue
    }
    out.push(
      number_parameter(group, "USED", [labels.length().to_double()], true),
    )
    add_text_array(out, group, "LABELS", labels)
    let fields = if group == "POINT" {
      ["DESCRIPTIONS"]
    } else {
      ["DESCRIPTIONS", "UNITS"]
    }
    for name in fields {
      let values = metadata_strings(m, group, name)
      add_text_array(
        out,
        group,
        name,
        indices.map(i => if i < values.length() { values[i] } else { "" }),
      )
    }
  }
  with_source_locks(m, { ..m, parameters: out, })
}

///|
fn renamed_metadata(
  t : Trial,
  points : Array[String],
  analog : Array[String],
) -> Metadata raise C3dError {
  if points == t.labels && analog == t.analog_labels {
    return t.metadata
  }
  let m = edited_metadata(t.metadata)
  let out = m.parameters.filter(p => {
    !((
      (p.group == "POINT" && points != t.labels) ||
      (p.group == "ANALOG" && analog != t.analog_labels)
    ) &&
    array_member(p.name, "LABELS"))
  })
  for
    (group, labels, old) in [
      ("POINT", points, t.labels),
      ("ANALOG", analog, t.analog_labels),
    ] {
    if labels != old && m.groups.iter().any(g => g.name == group) {
      add_text_array(out, group, "LABELS", labels)
    }
  }
  with_source_locks(m, { ..m, parameters: out, })
}

///|
fn frame_count_parameter(
  n : Int32,
  processor : Int32,
) -> Parameter raise C3dError {
  let exact = Float::from_double(n.to_double()).to_double() == n.to_double()
  number_parameter(
    "POINT",
    "FRAMES",
    [if exact { n.to_double() } else { 65535.0 }],
    n < 65535 || !exact,
    processor~,
  )
}

///|
fn cropped_metadata(source : Metadata, n : Int32) -> Metadata raise C3dError {
  let m = edited_metadata(source, timing=true)
  let out = m.parameters.filter(p => {
    p.group != "POINT" || (p.name != "FRAMES" && p.name != "LONG_FRAMES")
  })
  if m.groups.iter().any(g => g.name == "POINT") {
    out.push(frame_count_parameter(n, 84))
    if n >= 65535 &&
      Float::from_double(n.to_double()).to_double() == n.to_double() {
      out.push(number_parameter("POINT", "LONG_FRAMES", [n.to_double()], false))
    }
  }
  with_source_locks(m, { ..m, parameters: out, })
}

///|
fn units_metadata(
  source : Metadata,
  unit : String,
  scale : Double,
) -> Metadata raise C3dError {
  let m = edited_metadata(source, geometry=true)
  let out = m.parameters.filter(p => {
    p.group != "POINT" || (p.name != "UNITS" && p.name != "SCALE")
  })
  if m.groups.iter().any(g => g.name == "POINT") {
    out.push(text_parameter("POINT", "UNITS", [unit]))
    if scale != 0.0 && finite(scale) {
      out.push(number_parameter("POINT", "SCALE", [scale], false))
    }
  }
  with_source_locks(m, { ..m, parameters: out, })
}

// Rebuilt records have fresh payloads, but their edit protection belongs to
// the named field. Group ids may change. Never mutate the source arrays.

///|
fn with_source_locks(source : Metadata, rebuilt : Metadata) -> Metadata {
  let locked : Map[(String, String), Bool] = Map([])
  for p in source.parameters {
    if p.locked {
      locked[(p.group, p.name)] = true
    }
  }
  let groups = rebuilt.groups.map(g => {
    if source.groups.iter().any(old => old.name == g.name && old.locked) {
      { ..g, locked: true, }
    } else {
      g
    }
  })
  let parameters = rebuilt.parameters.map(p => {
    if !p.locked && locked.contains((p.group, p.name)) {
      { ..p, locked: true, }
    } else {
      p
    }
  })
  { groups, parameters, }
}
