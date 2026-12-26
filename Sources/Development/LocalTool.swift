import Foundation
import Darwin

// Only fixed executables and argument arrays are used. No shell, project PATH or user settings.
enum LocalTool {
    static func run(_ executable: String, _ arguments: [String], environment: [String: String] = [:],
                    seconds: Double = 15, output: Bool = false, includeWarnings: Bool = false,
                    input: Data? = nil) throws -> (status: Int32, data: Data) {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "HOME": "/var/empty"]
            .merging(environment) { _, value in value }
        let source = Pipe()
        process.standardInput = input != nil ? source : FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = output ? pipe : FileHandle.nullDevice
        process.standardError = output && includeWarnings ? pipe : FileHandle.nullDevice
        do { try process.run() } catch { throw ReviewBlock.unsupported }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        var data = Data()
        let fd = pipe.fileHandleForReading.fileDescriptor
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let writer = source.fileHandleForWriting
        let writeFD = writer.fileDescriptor
        var sent = 0
        if input != nil {
            guard fcntl(writeFD, F_SETNOSIGPIPE, 1) != -1, fcntl(writeFD, F_SETFL, O_NONBLOCK) != -1 else {
                process.terminate()
                throw ReviewBlock.unavailable
            }
        }
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime > deadline || data.count > 16_777_216 {
                if process.isRunning { process.terminate() }
                try Task.checkCancellation()
                throw ReviewBlock.unavailable
            }
            if let input, sent <= input.count {
                if sent == input.count {
                    try writer.close()
                    sent += 1
                } else {
                    let written = input.withUnsafeBytes { bytes in
                        write(writeFD, bytes.baseAddress!.advanced(by: sent), min(65_536, input.count - sent))
                    }
                    if written > 0 { sent += written; continue }
                    if written < 0 && errno != EAGAIN && errno != EINTR { throw ReviewBlock.unavailable }
                }
            }
            if output {
                let count = read(fd, &buffer, buffer.count)
                if count > 0 { data.append(contentsOf: buffer.prefix(count)); continue }
                if count < 0 && errno != EAGAIN && errno != EINTR { throw ReviewBlock.unavailable }
                if count == 0 && !process.isRunning { break }
            } else if !process.isRunning { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        process.waitUntilExit()
        guard process.terminationReason == .exit else { throw ReviewBlock.unavailable }
        return (process.terminationStatus, data)
    }
}

enum GitGuard {
    static func check(_ folder: String, disk: DeveloperDisk) throws {
        let parent = (folder as NSString).deletingLastPathComponent
        var ancestor = parent
        while !ancestor.isEmpty {
            // A linked .git marker, unreadable index or invalid repository fails closed.
            let marker = disk.home + "/" + ancestor + "/.git"
            var info = stat()
            if lstat(marker, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG || info.st_mode & S_IFMT == S_IFDIR,
                      !DeveloperDisk.protected(info) else { throw ReviewBlock.tracked }
                try checkIndex(folder, parent: parent, disk: disk)
                return
            }
            guard errno == ENOENT else { throw ReviewBlock.tracked }
            ancestor = (ancestor as NSString).deletingLastPathComponent
        }
        // Never skip an enclosing repository rooted at the home directory.
        var info = stat()
        guard lstat(disk.home + "/.git", &info) != 0, errno == ENOENT else { throw ReviewBlock.tracked }
    }

    private static func checkIndex(_ folder: String, parent: String, disk: DeveloperDisk) throws {
        let name = (folder as NSString).lastPathComponent
        let args = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
                    "-C", disk.home + "/" + parent]
        let env = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0",
                   "GIT_CEILING_DIRECTORIES": disk.home, "GIT_NO_LAZY_FETCH": "1"]
        func status(_ command: [String]) throws -> Int32 {
            try LocalTool.run("/usr/bin/git", args + command + ["--", name], environment: env).status
        }
        guard name.wholeMatch(of: /[.a-zA-Z0-9_-]+/) != nil,
              try status(["ls-files", "--cached", "--error-unmatch"]) == 1,
              try status(["check-ignore", "-q"]) == 0 else { throw ReviewBlock.tracked }
    }
}
