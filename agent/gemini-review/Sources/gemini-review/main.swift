import Foundation
import GeminiReviewCore

let tool = Tool(
    usage: AgyUsage.fetch, makeDriver: { try LiveDriver() },
    output: { print($0) })
exit(tool.run(Array(CommandLine.arguments.dropFirst())))
