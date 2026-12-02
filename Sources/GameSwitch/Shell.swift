import Foundation

enum Shell {
    @discardableResult
    static func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            NSLog("GameSwitch: 启动 %@ 失败: %@", path, error.localizedDescription)
            return (-1, "")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func runAsync(_ path: String, _ arguments: [String]) {
        DispatchQueue.global().async {
            let result = run(path, arguments)
            if result.status != 0 {
                NSLog("GameSwitch: %@ %@ 退出码 %d", path, arguments.joined(separator: " "), result.status)
            }
        }
    }
}
