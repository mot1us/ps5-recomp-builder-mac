import Foundation
import CryptoKit
import Darwin

final class BuildEngine: @unchecked Sendable {
    typealias Update = (String) -> Void
    private let lock = NSLock()
    private var cancelled = false
    private var active: Process?
    private var stopContainer: (() -> Void)?
    private var logHandle: FileHandle?
    private let update: Update
    let fm = FileManager.default

    init(update: @escaping Update) { self.update = update }

    func cancel() {
        lock.lock()
        cancelled = true
        let p = active
        let stop = stopContainer
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
        if let stop { DispatchQueue.global(qos: .utility).async { stop() } }
    }

    private func checkCancellation() throws {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw BuildError("Build cancelled. Completed compiler work is cached on this Mac.") }
    }

    private func log(_ line: String) {
        guard !line.isEmpty else { return }
        try? logHandle?.write(contentsOf: Data((line + "\n").utf8))
        update(line)
    }

    @discardableResult
    private func run(_ tool: URL, _ args: [String], quiet: Bool = false) throws -> String {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = tool
        proc.arguments = args
        proc.standardOutput = pipe
        proc.standardError = pipe
        proc.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        for key in ["DOCKER_HOST", "DOCKER_CONTEXT", "BUILDX_BUILDER", "DOCKER_CERT_PATH", "DOCKER_TLS_VERIFY"] {
            env.removeValue(forKey: key)
        }
        proc.environment = env
        lock.lock()
        if cancelled { lock.unlock(); throw BuildError("Build cancelled.") }
        do { try proc.run() }
        catch { lock.unlock(); throw error }
        active = proc
        lock.unlock()
        var remainder = Data()
        var tail = ""
        func line(_ data: Data) {
            let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
            if !quiet { log(value) }
            tail = String((tail + value + "\n").suffix(6000))
        }
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            remainder.append(chunk)
            while let end = remainder.firstIndex(of: 10) {
                line(Data(remainder[..<end]))
                remainder.removeSubrange(...end)
            }
            if remainder.count > 65536 { line(remainder); remainder.removeAll() }
        }
        if !remainder.isEmpty { line(remainder) }
        proc.waitUntilExit()
        lock.lock(); active = nil; lock.unlock()
        try checkCancellation()
        guard proc.terminationStatus == 0 else {
            let detail = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            throw BuildError(detail.isEmpty ? "\(tool.lastPathComponent) stopped with exit \(proc.terminationStatus)." : detail)
        }
        return tail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func fileHash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 4 * 1024 * 1024), !bytes.isEmpty {
            try checkCancellation()
            hash.update(data: bytes)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func release(_ project: Project, in cache: URL) throws -> URL {
        let destination = cache.appendingPathComponent(project.sha256)
        if fm.fileExists(atPath: destination.path), try fileHash(destination) == project.sha256 {
            log("Verified cached release from " + project.repository)
            return destination
        }
        let temporary = cache.appendingPathComponent(UUID().uuidString + ".part")
        defer { try? fm.removeItem(at: temporary) }
        log("Downloading " + project.asset + " from " + project.repository)
        try run(URL(fileURLWithPath: "/usr/bin/curl"), ["--fail", "--location", "--silent", "--show-error",
                "--proto", "=https", "--proto-redir", "=https", "--connect-timeout", "25", "--retry", "2",
                "--output", temporary.path, project.assetURL.absoluteString])
        guard try fileHash(temporary) == project.sha256 else {
            throw BuildError("The release checksum differs from the project definition. Check the upstream release.")
        }
        // POSIX rename atomically replaces a damaged or concurrently completed cache entry.
        guard rename(temporary.path, destination.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        log("Release checksum verified")
        return destination
    }

    static var dockerBinary: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = ["/Applications/Docker.app/Contents/Resources/bin/docker",
                     home + "/Applications/Docker.app/Contents/Resources/bin/docker",
                     "/usr/local/bin/docker", "/opt/homebrew/bin/docker", home + "/.docker/bin/docker"]
        return paths.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    private func dockerEndpoint(_ binary: URL) throws -> [String] {
        let socket = fm.homeDirectoryForCurrentUser.appendingPathComponent(".docker/run/docker.sock")
        let candidates = [socket.path, "/var/run/docker.sock"]
        func connected() -> [String]? {
            for path in candidates where fm.fileExists(atPath: path) {
                let endpoint = ["--host", "unix://" + path]
                if (try? run(binary, endpoint + ["info", "--format", "{{.ServerVersion}}"], quiet: true)) != nil { return endpoint }
            }
            return nil
        }
        if let endpoint = connected() { return endpoint }
        log("Starting local Docker Desktop")
        try run(URL(fileURLWithPath: "/usr/bin/open"), ["-g", "-a", "Docker"], quiet: true)
        for _ in 0..<100 {
            try checkCancellation()
            if let endpoint = connected() { return endpoint }
            Thread.sleep(forTimeInterval: 1.25)
        }
        throw BuildError("Open Docker Desktop, finish its first-run setup, and build again.")
    }

    private func bind(_ source: URL, _ target: String) -> String {
        let csvField = ("source=" + source.path).replacingOccurrences(of: "\"", with: "\"\"")
        return "type=bind,\"\(csvField)\",target=\(target),readonly"
    }

    private static func cleanup(_ binary: URL, _ endpoint: [String], _ name: String) {
        let process = Process()
        process.executableURL = binary
        process.arguments = endpoint + ["rm", "--force", name]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil { process.waitUntilExit() }
    }

    private func copyMedia(_ source: URL, to target: URL) throws {
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard !fm.fileExists(atPath: target.path) else { throw BuildError("The upstream output already contains the game-data destination.") }
        log("Adding your game data to the transfer folder")
        if clonefile(source.path, target.path, 0) == 0 { return }
        guard fm.createFile(atPath: target.path, contents: nil) else { throw BuildError("The output folder is not writable.") }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let dest = try FileHandle(forWritingTo: target)
        defer { try? dest.close() }
        let total = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        var copied = 0, last = 0
        while let bytes = try input.read(upToCount: 4 * 1024 * 1024), !bytes.isEmpty {
            try checkCancellation()
            try dest.write(contentsOf: bytes)
            copied += bytes.count
            let percent = total == 0 ? 0 : Int(Double(copied) / Double(total) * 100)
            if percent >= last + 10 { log("Copying game data \(percent)%"); last = percent }
        }
        try dest.synchronize()
    }

    private func checkTree(_ url: URL) throws {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
        func validate(_ item: URL) throws -> Bool {
            let v = try item.resourceValues(forKeys: keys)
            guard v.isSymbolicLink != true, v.isDirectory == true || v.isRegularFile == true else {
                throw BuildError("Unsupported output entry: " + item.lastPathComponent)
            }
            return v.isDirectory == true
        }
        guard try validate(url) else { return }
        var walkError: Error?
        if let walk = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, error in
            walkError = error; return false
        }) {
            for case let item as URL in walk { try checkCancellation(); _ = try validate(item) }
        }
        if let walkError { throw walkError }
    }

    private func prepareZip(_ project: Project, archive: URL, at built: URL) throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("recomp-zip-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let path = String(project.artifactPath.dropFirst("project/".count))
        log("Preparing the upstream release on macOS")
        try run(URL(fileURLWithPath: "/usr/bin/tar"), ["-x", "--no-same-owner", "--no-same-permissions", "-f", archive.path, "-C", temp.path, "--", path])
        let item = temp.appendingPathComponent(path)
        guard item.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(temp.resolvingSymlinksInPath().path + "/") else {
            throw BuildError("The release points outside its output directory.")
        }
        try checkTree(item)
        try fm.copyItem(at: item, to: built)
    }

    private func verifyOutput(_ project: Project, at built: URL) throws {
        func header(_ file: URL) throws -> Data? {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            return try handle.read(upToCount: 4)
        }
        if project.kind == "title" {
            struct Title: Decodable { let titleId: String }
            let param = try Data(contentsOf: built.appendingPathComponent("sce_sys/param.json"))
            guard try JSONDecoder().decode(Title.self, from: param).titleId == project.titleID else { throw BuildError("The output has an unexpected PS5 title ID.") }
            let magic = try header(built.appendingPathComponent("eboot.bin"))
            guard magic == Data([0x4f, 0x15, 0x3d, 0x1d]) || magic == Data([0x7f, 0x45, 0x4c, 0x46]) else {
                throw BuildError("The title folder has no recognized PS5 executable.")
            }
        } else {
            let magic = try header(built)
            guard magic == Data([0x7f, 0x46, 0x49, 0x48]) || magic == Data([0x7f, 0x43, 0x4e, 0x54]) else {
                throw BuildError("The output does not have a recognized PlayStation package header.")
            }
        }
        for item in project.requiredFiles ?? [] {
            let v = try built.appendingPathComponent(item).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v.isRegularFile == true, (v.fileSize ?? 0) > 0 else { throw BuildError("The output is missing " + item) }
        }
    }

    private func compile(_ project: Project, game: URL, asset: URL, model: String, built: URL) throws {
        guard let docker = Self.dockerBinary else { throw BuildError("Install Docker Desktop for Mac and try again.") }
        let uuid = UUID().uuidString.lowercased()
        let endpoint = try dockerEndpoint(docker)
        let runtime = AppFiles.resources.appendingPathComponent("Runtime")
        let runtimeBytes = try Data(contentsOf: runtime.appendingPathComponent("Dockerfile")) + Data(contentsOf: runtime.appendingPathComponent("worker.py"))
        let image = "ps5-recomp-mac-runtime:" + Self.digest(runtimeBytes).prefix(16)
        if (try? run(docker, endpoint + ["image", "inspect", "--format", "{{.Id}}", image], quiet: true)) == nil {
            log("Preparing the local Linux build tools")
            try run(docker, endpoint + ["build", "--platform", "linux/amd64", "--tag", image, runtime.path])
        }
        log("Reading your game file")
        let gameHash = try fileHash(game)
        let definition = try project.encoded()
        let key = Self.digest(definition + Data((gameHash + model).utf8))
        let volume = "ps5-recomp-cache-" + key.prefix(24)
        let temporary = fm.temporaryDirectory.appendingPathComponent("recomp-" + uuid)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temporary) }
        let spec = temporary.appendingPathComponent("project.json")
        try definition.write(to: spec)
        let name = "ps5-recomp-job-" + uuid
        let cleanup = { Self.cleanup(docker, endpoint, name) }
        lock.lock(); stopContainer = cleanup; lock.unlock()
        defer {
            cleanup()
            lock.lock(); stopContainer = nil; lock.unlock()
        }
        let gamePath = "/input/game." + game.pathExtension.lowercased()
        log("Preparing " + project.name)
        try run(docker, endpoint + ["create", "--platform", "linux/amd64", "--pull", "never", "--name", name, "--init",
            "--network", "none", "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
            "--mount", "type=volume,source=\(volume),target=/work",
            "--mount", bind(asset, "/run/upstream"), "--mount", bind(spec, "/run/project.json"), "--mount", bind(game, gamePath),
            image, gamePath, model], quiet: true)
        try run(docker, endpoint + ["start", "--attach", name])
        let status = try run(docker, endpoint + ["inspect", "--format", "{{.State.ExitCode}}", name], quiet: true)
        guard status == "0" else { throw BuildError("The upstream builder exited with code \(status). See the build log.") }
        log("Saving the PS5 output")
        try run(docker, endpoint + ["cp", "\(name):/shipment/\(project.artifactName)", built.path])
    }

    func build(_ project: Project, game selected: URL, to folder: URL, model: String) throws -> URL {
        try project.check()
        let game = selected.resolvingSymlinksInPath()
        let ext = game.pathExtension.lowercased()
        guard ["base", "pro"].contains(model),
              project.extensions.contains(ext), try game.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw BuildError(project.inputHint)
        }
        let uuid = UUID().uuidString.lowercased()
        let logs = try AppFiles.directory(.applicationSupportDirectory).appendingPathComponent("Logs")
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        let logFile = logs.appendingPathComponent("\(project.id)-\(uuid).log")
        guard fm.createFile(atPath: logFile.path, contents: nil) else { throw BuildError("Could not open the build log.") }
        logHandle = try FileHandle(forWritingTo: logFile)
        defer { try? logHandle?.close(); logHandle = nil }
        log("Build log: " + logFile.path)
        log("Checking the selected game file")
        try MediaCheck.validate(game, for: project)

        let cache = try AppFiles.directory(.cachesDirectory).appendingPathComponent("Downloads")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        let asset = try release(project, in: cache)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = folder.appendingPathComponent(".recomp-" + uuid)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { if fm.fileExists(atPath: stage.path) { try? fm.removeItem(at: stage) } }
        let base = project.kind == "title" ? stage.appendingPathComponent("homebrew") : stage
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let built = base.appendingPathComponent(project.artifactName)
        if project.preparesRelease {
            try prepareZip(project, archive: asset, at: built)
        } else {
            try compile(project, game: game, asset: asset, model: model, built: built)
        }
        try checkTree(built)
        try verifyOutput(project, at: built)

        if let destination = project.mediaDestination {
            let relative = destination.replacingOccurrences(of: "{ext}", with: ext)
            let media = stage.appendingPathComponent(relative)
            try copyMedia(game, to: media)
        }
        try checkCancellation()
        let note = project.name + " " + project.version + "\n\n" + project.install + "\n\nProject: " + project.repositoryURL.absoluteString + "\n"
        try note.write(to: stage.appendingPathComponent("Install.txt"), atomically: true, encoding: .utf8)
        let basename = project.id + "-" + project.tag + "-PS5"
        var number = 1
        while true {
            let suffix = number == 1 ? "" : "-\(number)"
            let result = folder.appendingPathComponent(basename + suffix)
            if fm.fileExists(atPath: result.path) { number += 1; continue }
            do { try fm.moveItem(at: stage, to: result); log("Transfer folder ready"); return result }
            catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError { number += 1 }
        }
    }
}
