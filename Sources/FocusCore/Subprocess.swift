import Foundation

/// The one place FocusCore and the app start another program.
public enum Subprocess {
    public struct Result: Equatable {
        /// The exit status, or -1 if the program could not be started.
        public var status: Int32
        public var output: String
        public var errorOutput: String

        public init(status: Int32, output: String, errorOutput: String) {
            self.status = status
            self.output = output
            self.errorOutput = errorOutput
        }
    }

    /// Run `program` (an absolute path) and wait for it. The program gets
    /// exactly `environment`, nothing inherited, and no input.
    public static func run(_ program: String, _ arguments: [String], environment: [String: String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.environment = environment
        let output = Pipe(), errorOutput = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errorOutput
        do {
            try process.run()
        } catch {
            return Result(status: -1, output: "", errorOutput: "")
        }
        // Read both pipes at once, so a program that fills one while we wait
        // on the other cannot stall.
        final class Collected { var data = Data() }
        let errors = Collected()
        let reading = DispatchGroup()
        DispatchQueue.global().async(group: reading) {
            errors.data = errorOutput.fileHandleForReading.readDataToEndOfFile()
        }
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        reading.wait()
        process.waitUntilExit()
        return Result(status: process.terminationStatus,
                      output: String(decoding: outputData, as: UTF8.self),
                      errorOutput: String(decoding: errors.data, as: UTF8.self))
    }
}
