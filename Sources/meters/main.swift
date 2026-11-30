import Darwin
import Foundation
import MetersCore

let usage = """
Usage: meters [--json] [--live] [claude|codex|antigravity|zai ...]
       meters hook <plan> <start|stop>
       meters --help
"""
let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "hook" {
    alarm(1)
    guard arguments.count == 3 else { exit(0) }
    Running.hook(plan: arguments[1], action: arguments[2])
    exit(0)
}
if arguments == ["--help"] {
    print(usage)
    exit(0)
}

let flags = arguments.filter { $0 == "--json" || $0 == "--live" }
let selected = arguments.filter { !flags.contains($0) }
let ids = Set(Plans.readers.map(\.id))
guard selected.allSatisfy(ids.contains), Set(flags).count == flags.count else {
    FileHandle.standardError.write(Data((usage + "\n").utf8))
    exit(2)
}

let plans = selected.isEmpty ? nil : selected
let snapshot = if flags.contains("--live") { await Meters.liveAndSave(plans: plans) }
               else { await Meters.cachedOrLive(plans: plans) }
if flags.contains("--json") {
    let output = try MetersJSON.encoder.encode(snapshot)
    FileHandle.standardOutput.write(output)
    FileHandle.standardOutput.write(Data([10]))
} else {
    print(TerminalFormat.text(snapshot))
}
