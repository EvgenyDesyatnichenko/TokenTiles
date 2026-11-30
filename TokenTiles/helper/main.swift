import Foundation
if CommandLine.arguments.dropFirst().elementsEqual(["--claude-meter"]) { ClaudeMeter.capture() }
