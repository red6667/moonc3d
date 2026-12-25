///|
fn channel_indices(
  available : Array[String],
  requested : Array[String],
) -> Array[Int32] raise C3dError {
  validate_labels(requested)
  let indices = []
  let by_label : Map[String, Int32] = Map([])
  for i, label in available {
    by_label[label] = i
  }
  for label in requested {
    match by_label.get(label) {
      Some(i) => indices.push(i)
      None => raise Invalid("unknown channel: " + label)
    }
  }
  indices
}

// Selection also reorders channels. Empty lists explicitly remove a channel family.

///|
pub fn Trial::select(
  self : Trial,
  points~ : Array[String],
  analog~ : Array[String],
  limits~ : Limits = Limits::default(),
) -> Trial raise C3dError {
  self.validate(limits~)
  let pi = channel_indices(self.labels, points)
  let ai = channel_indices(self.analog_labels, analog)
  let frames = self.frames.map(f => {
    points: pi.map(i => f.points[i]),
    analog: if ai.length() == 0 {
      []
    } else {
      f.analog.map(row => ai.map(i => row[i]))
    },
  })
  {
    ..self,
    metadata: selected_metadata(self, points, pi, analog, ai),
    header_events: self.header_events.copy(),
    labels: points.copy(),
    analog_labels: analog.copy(),
    analog_per_frame: if ai.length() == 0 {
      0
    } else {
      self.analog_per_frame
    },
    frames,
  }
}

///|
pub fn Trial::rename(
  self : Trial,
  points~ : Array[String],
  analog~ : Array[String],
  limits~ : Limits = Limits::default(),
) -> Trial raise C3dError {
  self.validate(limits~)
  require(
    points.length() == self.labels.length() &&
    analog.length() == self.analog_labels.length(),
    "rename must keep channel counts",
  )
  validate_labels(points)
  validate_labels(analog)
  {
    ..self,
    metadata: renamed_metadata(self, points, analog),
    labels: points.copy(),
    analog_labels: analog.copy(),
  }
}
