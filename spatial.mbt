///|
fn meters_per_unit(unit : String) -> Double raise C3dError {
  match unit {
    "m" => 1.0
    "cm" => 0.01
    "mm" => 0.001
    _ => raise Invalid("unsupported spatial unit: " + unit)
  }
}

// Analog samples remain in their independently calibrated units.

///|
pub fn Trial::convert_units(
  self : Trial,
  unit : String,
  limits~ : Limits = Limits::default(),
) -> Trial raise C3dError {
  self.validate(limits~)
  let ratio = meters_per_unit(self.units) / meters_per_unit(unit)
  if unit == self.units {
    return self
  }
  let source = scalar(self.metadata, "POINT", "SCALE", 0.0)
  let target = Float::from_double(physical_grid(self, source, unit)).to_double()
  require(
    source == 0.0 || (target != 0.0 && finite(target)),
    "converted scale out of range",
  )
  let frames = self.frames.map(f => {
    ..f,
    points: f.points.map(p => {
      if p.residual < 0.0 {
        p
      } else {
        {
          ..p,
          x: p.x * ratio,
          y: p.y * ratio,
          z: p.z * ratio,
          residual: p.residual * ratio,
        }
      }
    }),
  })
  let out = {
    ..self,
    units: unit,
    frames,
    metadata: units_metadata(self.metadata, unit, target),
  }
  out.validate(limits~)
  out
}

// Right handed rigid transform: row-major 3x3 rotation, translation in trial units.
// Orthonormality and positive determinant are required; residuals retain their meaning.

///|
pub fn Trial::transform(
  self : Trial,
  rotation : Array[Double],
  translation : Array[Double],
  limits~ : Limits = Limits::default(),
) -> Trial raise C3dError {
  self.validate(limits~)
  require(
    rotation.length() == 9 && translation.length() == 3,
    "rigid transform shape mismatch",
  )
  for v in rotation {
    require(finite(v), "nonfinite rotation")
  }
  for v in translation {
    require(finite(v), "nonfinite translation")
  }
  for i in 0..<3 {
    for j in 0..<3 {
      let mut dot = 0.0
      for k in 0..<3 {
        dot += rotation[i * 3 + k] * rotation[j * 3 + k]
      }
      let expected = if i == j { 1.0 } else { 0.0 }
      require(
        (dot - expected).abs() <= 0.0000001,
        "rotation is not orthonormal",
      )
    }
  }
  let r = rotation
  let det = r[0] * (r[4] * r[8] - r[5] * r[7]) -
    r[1] * (r[3] * r[8] - r[5] * r[6]) +
    r[2] * (r[3] * r[7] - r[4] * r[6])
  require((det - 1.0).abs() <= 0.0000001, "rotation must preserve handedness")
  let out = {
    ..self,
    metadata: edited_metadata(self.metadata, geometry=true),
    frames: self.frames.map(f => {
      ..f,
      points: f.points.map(p => {
        if p.residual < 0.0 {
          p
        } else {
          {
            ..p,
            x: r[0] * p.x + r[1] * p.y + r[2] * p.z + translation[0],
            y: r[3] * p.x + r[4] * p.y + r[5] * p.z + translation[1],
            z: r[6] * p.x + r[7] * p.y + r[8] * p.z + translation[2],
          }
        }
      }),
    }),
  }
  out.validate(limits~)
  out
}

// POINT:SCALE can hold only a single-precision value. The samples still
// carry the unrounded grid after a unit change. Infer it from a nonzero
// packed tick, only if both the original Float and its conversion back to
// the current metadata can be verified. No trial fields or caches needed.

///|
fn physical_grid(
  t : Trial,
  source : Double,
  target : String,
) -> Double raise C3dError {
  let fallback = rescale_grid(source, t.units, target)
  if source == 0.0 {
    return fallback
  }
  let scale = source.abs()
  let mut anchor = 0.0
  for f in t.frames {
    for p in f.points {
      if p.residual < 0.0 {
        continue
      }
      if p.residual != 0.0 {
        anchor = p.residual
      } else if source > 0.0 {
        anchor = p.x.abs().max(p.y.abs()).max(p.z.abs())
      }
      if anchor > 0.0 {
        break
      }
    }
    if anchor > 0.0 {
      break
    }
  }
  let ticks = (anchor / scale).round()
  if ticks < 1.0 || ticks > 32768.0 {
    return fallback
  }
  for unit in ["mm", "cm", "m"] {
    if unit == t.units {
      continue
    }
    let ratio = meters_per_unit(unit) / meters_per_unit(t.units)
    let original = Float::from_double(anchor / ticks / ratio).to_double()
    let grid = rescale_grid(original, unit, t.units)
    if Float::from_double(grid).to_double() == scale &&
      (anchor / grid - ticks).abs() <= 0.0000000001 {
      let result = rescale_grid(original, unit, target)
      return if source < 0.0 { -result } else { result }
    }
  }
  fallback
}

// Apply one integral factor directly to the source grid. A chain of
// decimal multiplications can flip an exact Float midpoint by one ULP.

///|
fn rescale_grid(
  value : Double,
  from : String,
  to : String,
) -> Double raise C3dError {
  let a = meters_per_unit(from)
  let b = meters_per_unit(to)
  if a >= b {
    value * (a / b).round()
  } else {
    value / (b / a).round()
  }
}
