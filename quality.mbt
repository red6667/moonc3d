///|
#derive(Debug, Eq)
pub(all) struct MarkerQuality {
  label : String
  valid : Int32
  missing : Int32
  longest_gap : Int32
  minimum : Array[Double]?
  maximum : Array[Double]?
  mean_residual : Double?
}

///|
#derive(Debug, Eq)
pub(all) struct AnalogQuality {
  label : String
  count : Int32
  minimum : Double
  maximum : Double
  mean : Double
}

// Bounds exclude missing points. None denotes no valid observations.

///|
pub fn Trial::marker_quality(
  self : Trial,
  limits~ : Limits = Limits::default(),
) -> Array[MarkerQuality] raise C3dError {
  self.validate(limits~)
  let out = []
  for i in 0..<self.labels.length() {
    let low = [0.0, 0.0, 0.0]
    let high = [0.0, 0.0, 0.0]
    let mut valid = 0
    let mut run = 0
    let mut longest_gap = 0
    let mut residual = 0.0
    for f in self.frames {
      let p = f.points[i]
      if p.residual < 0.0 {
        run += 1
        if run > longest_gap {
          longest_gap = run
        }
      } else {
        let xyz = [p.x, p.y, p.z]
        for k in 0..<3 {
          if valid == 0 || xyz[k] < low[k] {
            low[k] = xyz[k]
          }
          if valid == 0 || xyz[k] > high[k] {
            high[k] = xyz[k]
          }
        }
        valid += 1
        residual += (p.residual - residual) / valid.to_double()
        run = 0
      }
    }
    out.push({
      label: self.labels[i],
      valid,
      missing: self.frames.length() - valid,
      longest_gap,
      minimum: if valid == 0 {
        None
      } else {
        Some(low)
      },
      maximum: if valid == 0 {
        None
      } else {
        Some(high)
      },
      mean_residual: if valid == 0 {
        None
      } else {
        Some(residual)
      },
    })
  }
  out
}

// Keep the rounding errors as non-overlapping partial sums. One running
// compensation term is insufficient when several magnitude bands cancel.
// Split off exact multiples of 2^1023 before addition so even two maximum
// finite samples cannot overflow. The sample budget bounds the carry count.

///|
const SUM_BLOCK : Double = 8.98846567431158e307

///|
fn accumulate(parts : Array[Double], value : Double) -> Int32 {
  let mut carry = 0
  let mut x = value
  if x.abs() >= SUM_BLOCK {
    carry = if x > 0.0 { 1 } else { -1 }
    x -= carry.to_double() * SUM_BLOCK
  }
  let mut used = 0
  for i in 0..<parts.length() {
    let y = parts[i]
    let high = x + y
    let low = if x.abs() >= y.abs() { y - (high - x) } else { x - (high - y) }
    if low != 0.0 {
      parts[used] = low
      used += 1
    }
    x = high
    if x.abs() >= SUM_BLOCK {
      let sign = if x > 0.0 { 1 } else { -1 }
      carry += sign
      x -= sign.to_double() * SUM_BLOCK
    }
  }
  while parts.length() > used {
    ignore(parts.pop())
  }
  if x != 0.0 {
    parts.push(x)
  }
  carry
}

///|
fn finish_mean(parts : Array[Double], blocks : Int32, count : Int32) -> Double {
  let n = count.to_double()
  let mut total = 0.0
  if blocks != 0 {
    // Cancel the last block against the leading term before folding in
    // smaller errors; otherwise cancellation can erase them a second time.
    if blocks.abs() == 1 &&
      !parts.is_empty() &&
      parts[parts.length() - 1] * blocks.to_double() < 0.0 {
      total = blocks.to_double() * SUM_BLOCK + parts.pop().unwrap()
    } else {
      for p in parts {
        total += p
      }
      return (blocks.to_double() + total / SUM_BLOCK) / n * SUM_BLOCK
    }
  }
  for p in parts {
    total += p
  }
  total / n
}

///|
pub fn Trial::analog_quality(
  self : Trial,
  limits~ : Limits = Limits::default(),
) -> Array[AnalogQuality] raise C3dError {
  self.validate(limits~)
  let out = []
  for i in 0..<self.analog_labels.length() {
    let mut count = 0
    let mut low = 0.0
    let mut high = 0.0
    let mut blocks = 0
    let parts = []
    for f in self.frames {
      for row in f.analog {
        let v = row[i]
        if count == 0 || v < low {
          low = v
        }
        if count == 0 || v > high {
          high = v
        }
        count += 1
        blocks += accumulate(parts, v)
      }
    }
    let mean = finish_mean(parts, blocks, count).max(low).min(high)
    require(finite(mean), "analog mean overflow")
    out.push({
      label: self.analog_labels[i],
      count,
      minimum: low,
      maximum: high,
      mean,
    })
  }
  out
}

///|
pub extend MarkerQuality with @debug.Debug::{to_repr}

///|
pub extend MarkerQuality with Eq::{equal, not_equal}

///|
pub extend AnalogQuality with @debug.Debug::{to_repr}

///|
pub extend AnalogQuality with Eq::{equal, not_equal}
