///|
test "time windows use sample timestamps at floating point boundaries" {
  let base = sample_trial()
  let t = { ..base, frames: Array::makei(7, _ => base.frames[0]), }
  // The full stored interval must include exactly seven sample timestamps.
  assert_eq(t.time_window(0.0, t.duration()).frames.length(), 7)
  // A bound produced by frame_time must not skip its own sample.
  let many = { ..base, frames: Array::makei(32, _ => base.frames[0]), }
  for i in 0..<31 {
    let window = many.time_window(many.frame_time(i), many.frame_time(i + 1))
    assert_eq(window.first_frame, many.first_frame + i)
    assert_eq(window.frames.length(), 1)
  }
}

///|
test "JSON bridge preserves depth and duplicate-key rejection after label migration" {
  fn rejection(text : String) -> String {
    try {
      let _ = process_json(text)
      "accepted"
    } catch {
      Invalid(message) => message
    }
  }
  fn nested_request(levels : Int32) -> String {
    let mut value = "0"
    for _ in 0..<levels {
      value = "[" + value + "]"
    }
    "{\"schema\":\"moonc3d/1\",\"op\":" + value + ",\"hex\":\"\"}"
  }
  check_json_depth("{\"x\":\"[[[[[[[[[[[[[[[[[[[[\\\"}[]\"}", 16)
  // The root object plus 15 arrays fits the 16-container budget.
  assert_eq(rejection(nested_request(15)), "expected string: op")
  assert_eq(rejection(nested_request(16)), "invalid JSON request")
  assert_eq(
    rejection("{\"schema\":\"moonc3d/1\",\"schema\":\"moonc3d/1\"}"),
    "invalid JSON request",
  )
}
