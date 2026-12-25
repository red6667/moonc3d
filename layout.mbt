///|
#derive(Debug, Eq)
pub(all) struct Layout {
  header : Header
  metadata : Metadata
  labels : Array[String]
  analog_labels : Array[String]
  units : String
  analog_scales : Array[Double]
  analog_offsets : Array[Double]
  unsigned_analog : Bool
  frame_bytes : Int32
}

///|
fn labels_from(
  m : Metadata,
  group : String,
  count : Int32,
) -> Array[String] raise C3dError {
  let a = metadata_strings(m, group, "LABELS")
  if a.length() == 0 && count > 0 {
    return Array::makei(count, i => group + "_" + (i + 1).to_string())
  }
  // Extra POINT trajectories can be referenced by number. Reserve all real
  // names first so a generated label can never hide a named trajectory.
  require(
    group == "POINT" || a.length() >= count,
    "insufficient channel labels",
  )
  let labels = Array::makei(count.min(a.length()), i => a[i])
  validate_labels(labels)
  if labels.length() < count {
    let used : Map[String, Bool] = Map([])
    for label in labels {
      used[label] = true
    }
    let mut index = labels.length()
    while labels.length() < count {
      index += 1
      let candidate = "POINT_" + index.to_string()
      if !used.contains(candidate) {
        labels.push(candidate)
      }
    }
  }
  labels
}

///|
fn numeric_vector(
  m : Metadata,
  name : String,
  n : Int32,
  kind : Int32,
) -> Array[Double] raise C3dError {
  // Calibration is required for actual samples, including floating-point data.
  // Validate every segment's representation, not just the first one's type.
  let a = []
  for segment in 1..<=258 {
    let key = array_name(name, segment)
    match m.find("ANALOG", key) {
      None => break
      Some(_) => {
        let p = required_parameter(m, "ANALOG", key, kind)
        for x in p.numbers() {
          a.push(x)
        }
      }
    }
  }
  require(a.length() >= n, "missing or insufficient ANALOG:" + name)
  Array::makei(n, i => a[i])
}

///|
pub fn inspect(
  bytes : Bytes,
  limits~ : Limits = Limits::default(),
) -> Layout raise C3dError {
  let h = read_header(bytes, limits~)
  let m = read_metadata(bytes, limits~)
  let h = verify_extended_frames(m, h)
  // A zero analog word count has no subframes, even if the unused header
  // field retains an acquisition setting. read_header still exposes raw data.
  let h = if h.analog_values == 0 { { ..h, analog_per_frame: 0, } } else { h }
  require(
    h.last_frame - h.first_frame + 1 <= limits.max_frames,
    "frame budget exceeded",
  )
  let nchan = if h.analog_per_frame == 0 {
    0
  } else {
    h.analog_values / h.analog_per_frame
  }
  require(
    counter_in(m, "POINT", "USED", h.point_count.to_double()) ==
    h.point_count.to_double(),
    "POINT:USED disagrees with header",
  )
  require(
    counter(m, "DATA_START", h.data_block.to_double()) ==
    h.data_block.to_double(),
    "POINT:DATA_START disagrees with header",
  )
  let rate = scalar(m, "POINT", "RATE", h.frame_rate)
  require(
    (rate - h.frame_rate).abs() <= h.frame_rate * 0.00001,
    "POINT:RATE disagrees with header",
  )
  require(
    scalar(m, "POINT", "SCALE", h.scale) == h.scale,
    "POINT:SCALE disagrees with header",
  )
  require(
    counter_in(m, "ANALOG", "USED", nchan.to_double()) == nchan.to_double(),
    "ANALOG:USED disagrees with header",
  )
  if nchan > 0 {
    let arate = scalar(
      m,
      "ANALOG",
      "RATE",
      h.frame_rate * h.analog_per_frame.to_double(),
    )
    // Both rates are stored independently with 24 significant binary bits.
    // Preserve the legacy tolerance, but allow their combined rounding error
    // at the analog rate (two half-ULPs, with a small guard for the product).
    let expected = h.frame_rate * h.analog_per_frame.to_double()
    let tolerance = (h.frame_rate * 0.00001).max(expected * 0.00000012)
    require(
      (arate - expected).abs() <= tolerance,
      "ANALOG:RATE disagrees with header",
    )
  }
  let labels = labels_from(m, "POINT", h.point_count)
  let analog_labels = if nchan == 0 {
    []
  } else {
    labels_from(m, "ANALOG", nchan)
  }
  let units = match m.find("POINT", "UNITS") {
    None => ""
    Some(p) => {
      let a = p.strings()
      require(a.length() == 1, "invalid POINT:UNITS")
      a[0]
    }
  }
  // ANALOG:USED == 0 makes every other ANALOG parameter inactive (C3D).
  let unsigned_analog = if nchan == 0 {
    false
  } else {
    match m.find("ANALOG", "FORMAT") {
      None => false
      Some(p) => {
        let a = p.strings()
        require(
          a.length() == 1 && (a[0] == "SIGNED" || a[0] == "UNSIGNED"),
          "unsupported ANALOG:FORMAT",
        )
        a[0] == "UNSIGNED"
      }
    }
  }
  let scales = if nchan == 0 {
    []
  } else {
    numeric_vector(m, "SCALE", nchan, 4)
  }
  let offsets = if nchan == 0 {
    []
  } else {
    numeric_vector(m, "OFFSET", nchan, 2)
  }
  let gen = if nchan == 0 {
    1.0
  } else {
    let p = required_parameter(m, "ANALOG", "GEN_SCALE", 4)
    let a = p.numbers()
    require(a.length() == 1 && a[0] != 0.0, "invalid ANALOG:GEN_SCALE")
    a[0]
  }
  if unsigned_analog {
    for i in 0..<offsets.length() {
      if offsets[i] < 0.0 {
        offsets[i] += 65536.0
      }
    }
  }
  for i in 0..<scales.length() {
    scales[i] *= gen
    require(finite(scales[i]) && scales[i] != 0.0, "invalid analog scale")
  }
  let frame_count = h.last_frame - h.first_frame + 1
  require(frame_count > 0, "invalid effective frame range")
  let values = h.point_count * 4 + h.analog_values
  require(
    values <= limits.max_samples &&
    (values == 0 || frame_count <= limits.max_samples / values),
    "sample budget exceeded",
  )
  let frame_bytes = values * (if h.scale < 0.0 { 4 } else { 2 })
  let available = bytes.length() - (h.data_block - 1) * 512
  require(
    frame_bytes == 0 || frame_count <= available / frame_bytes,
    "truncated frame data",
  )
  {
    header: h,
    metadata: m,
    labels,
    analog_labels,
    units,
    analog_scales: scales,
    analog_offsets: offsets,
    unsigned_analog,
    frame_bytes,
  }
}

///|
pub extend Layout with @debug.Debug::{to_repr}

///|
pub extend Layout with Eq::{equal, not_equal}
