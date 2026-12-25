// Frame windows are zero-based, half-open; original C3D frame numbers survive cropping.

///|
pub fn Trial::crop(
  self : Trial,
  start : Int32,
  end : Int32,
  limits~ : Limits = Limits::default(),
) -> Trial raise C3dError {
  self.validate(limits~)
  require(
    start >= 0 && end > start && end <= self.frames.length(),
    "invalid frame window",
  )
  let unchanged = start == 0 && end == self.frames.length()
  {
    ..self,
    first_frame: self.first_frame + start,
    metadata: if unchanged {
      self.metadata
    } else {
      cropped_metadata(self.metadata, end - start)
    },
    header_events: if unchanged {
      self.header_events.copy()
    } else {
      []
    },
    frames: Array::makei(end - start, i => self.frames[start + i]),
  }
}

// Timestamp zero denotes the first stored point frame, independent of first_frame.

///|
pub fn Trial::frame_time(self : Trial, index : Int32) -> Double raise C3dError {
  require(
    index >= 0 && index < self.frames.length(),
    "frame index out of range",
  )
  self.validate_timebase()
  index.to_double() / self.point_rate
}

// Select frames whose sample timestamps lie in [start_seconds, end_seconds).

///|
pub fn Trial::time_window(
  self : Trial,
  start_seconds : Double,
  end_seconds : Double,
  limits~ : Limits = Limits::default(),
) -> Trial raise C3dError {
  self.validate(limits~)
  require(
    finite(start_seconds) &&
    finite(end_seconds) &&
    start_seconds >= 0.0 &&
    end_seconds > start_seconds &&
    end_seconds <= self.duration(),
    "invalid time window",
  )
  let start = self.timestamp_index(start_seconds)
  let end = self.timestamp_index(end_seconds)
  self.crop(start, end, limits~)
}

// Compare the actual timestamps rather than multiplying by rate and rounding.
// For example, (7.0 / 100.0) * 100.0 is greater than 7 in binary64.

///|
fn Trial::timestamp_index(self : Trial, seconds : Double) -> Int32 {
  let mut low = 0
  let mut high = self.frames.length()
  while low < high {
    let mid = low + (high - low) / 2
    if mid.to_double() / self.point_rate < seconds {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}
