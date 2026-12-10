import Foundation
import Testing

// A terminal's settings in a form tests can compare: termios has no `==`.
struct TerminalSettings: Equatable {
    var inputFlags: tcflag_t
    var outputFlags: tcflag_t
    var controlFlags: tcflag_t
    var localFlags: tcflag_t
    var controlCharacters: [cc_t]
    var inputSpeed: speed_t
    var outputSpeed: speed_t

    // The settings of the terminal `fileDescriptor` now.
    init(of fileDescriptor: Int32) throws {
        var settings = termios()
        try #require(tcgetattr(fileDescriptor, &settings) == 0)
        inputFlags = settings.c_iflag
        outputFlags = settings.c_oflag
        controlFlags = settings.c_cflag
        localFlags = settings.c_lflag
        controlCharacters = withUnsafeBytes(of: settings.c_cc) { Array($0) }
        inputSpeed = settings.c_ispeed
        outputSpeed = settings.c_ospeed
    }

    // The control character at `index`, such as `VMIN`.
    subscript(control index: Int32) -> cc_t {
        get { controlCharacters[Int(index)] }
        set { controlCharacters[Int(index)] = newValue }
    }

    // Applies these settings to the terminal `fileDescriptor` now.
    func apply(to fileDescriptor: Int32) throws {
        var settings = termios()
        settings.c_iflag = inputFlags
        settings.c_oflag = outputFlags
        settings.c_cflag = controlFlags
        settings.c_lflag = localFlags
        withUnsafeMutableBytes(of: &settings.c_cc) { bytes in
            bytes.copyBytes(from: controlCharacters)
        }
        settings.c_ispeed = inputSpeed
        settings.c_ospeed = outputSpeed
        try #require(tcsetattr(fileDescriptor, TCSANOW, &settings) == 0)
    }
}

// The file status flags of `fileDescriptor`, such as `O_NONBLOCK`.
func statusFlags(of fileDescriptor: Int32) throws -> Int32 {
    let flags = fcntl(fileDescriptor, F_GETFL)
    try #require(flags != -1)
    return flags
}

// Makes reads and writes of `fileDescriptor` fail rather than wait.
func setNonBlocking(_ fileDescriptor: Int32) throws {
    let flags = try statusFlags(of: fileDescriptor)
    try #require(fcntl(fileDescriptor, F_SETFL, flags | O_NONBLOCK) == 0)
}
