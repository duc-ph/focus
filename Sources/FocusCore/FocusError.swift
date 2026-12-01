import Foundation

/// Every error FocusCore throws. `message` is what the helper prints after
/// "focus: error: ".
public enum FocusError: Error, Equatable {
    case config(String)        // malformed configuration
    case duration(String)      // unparsable duration text
    case insecurePath(String)  // a path root must not trust
    case io(String)            // file or process failure
    case usage(String)         // bad command line

    public var message: String {
        switch self {
        case .config(let m), .duration(let m), .insecurePath(let m), .io(let m), .usage(let m):
            return m
        }
    }
}
