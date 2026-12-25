///|
#cfg(target="js")
fn argument_offset() -> Int32 {
  2
}

///|
#cfg(not(target="js"))
fn argument_offset() -> Int32 {
  1
}

///|
// Let Node drain stdout; process.exit() may truncate a pending pipe write.
#cfg(target="js")
extern "js" fn command_failed() -> Unit =
  #| () => { process.exitCode = 1; }

///|
// Normal exit flushes native stdout. An uncaught failure aborts instead.
#cfg(not(target="js"))
fn command_failed() -> Unit {
  @env.exit(1)
}

///|
fn main {
  let args = @env.args()
  if args.length() != argument_offset() + 1 {
    println(
      "{\"error\":\"pass one moonc3d/1 JSON request argument; see README\"}",
    )
    command_failed()
  } else {
    println(@moonc3d.process_json(args[argument_offset()])) catch {
      error => {
        println(
          Json::object({ "error": Json::string(@debug.to_string(error)) }).stringify(),
        )
        command_failed()
      }
    }
  }
}
