import ArgumentParser
import SystemPackage

import func Naplater.greet

@main
struct Command: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "naplater",
    abstract:
      "Keeps a Mac awake for as long as you say or until something ends, and shows what else keeps it awake",
    discussion: """
      Example: naplater umpty

      Exit codes: 0 success, 1 failure, 2 wrong usage.
      """,
    version: "0.1.0"
  )

  @Argument(help: "Who to greet.")
  var name = "world"

  func run() throws {
    try FileDescriptor.standardOutput.writeAll("\(greet(name))\n".utf8)
  }

  static func main() {
    do {
      var command = try parseAsRoot()
      try command.run()
    } catch Errno.brokenPipe {
      return
    } catch  where exitCode(for: error) == .validationFailure {
      _ = try? FileDescriptor.standardError.writeAll("\(fullMessage(for: error))\n".utf8)
      exit(withError: ExitCode(2))
    } catch {
      exit(withError: error)
    }
  }
}
