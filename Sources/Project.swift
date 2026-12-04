import Foundation
import CryptoKit

struct BuildError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

struct Project: Codable, Identifiable, Equatable {
    let id, name, game, repository, version, tag, asset, sha256, format: String
    let extensions: [String]
    let inputHint, workingDirectory: String
    let command: [String]
    let artifactPath, kind: String
    let titleID: String?
    let mediaDestination: String?
    let requiredFiles: [String]?
    let nupTitle: String?
    let nupVersion: Int?
    let n64SHA1: String?
    let install, detail: String

    var repositoryURL: URL { URL(string: "https://github.com")!.appendingPathComponent(repository) }
    var assetURL: URL { repositoryURL.appendingPathComponent("releases/download").appendingPathComponent(tag).appendingPathComponent(asset) }
    var hasModelChoice: Bool { command.contains { $0.contains("{model}") } }
    var preparesRelease: Bool { command.isEmpty && format == "zip" && artifactPath.hasPrefix("project/") }
    var artifactName: String { (artifactPath as NSString).lastPathComponent }
    var action: String { command.isEmpty ? "Prepare for PS5" : "Build for PS5" }

    func check() throws {
        func match(_ s: String, _ pattern: String) -> Bool {
            s.range(of: pattern, options: .regularExpression) != nil
        }
        func relative(_ s: String) -> Bool {
            !s.isEmpty && !s.hasPrefix("/") && !s.contains("\\") && !s.contains(":") &&
            !s.components(separatedBy: "/").contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) &&
            !s.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        }
        guard match(id, "^[a-z0-9][a-z0-9-]{0,62}$"),
              match(repository, "^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$"),
              relative(repository), relative(tag), !tag.contains("/"), relative(asset), !asset.contains("/"),
              match(sha256, "^[0-9a-f]{64}$"), ["zip", "appImage"].contains(format),
              !name.isEmpty, !game.isEmpty, !version.isEmpty, !extensions.isEmpty,
              extensions.allSatisfy({ match($0, "^[a-z0-9]{1,10}$") }),
              workingDirectory == "." || relative(workingDirectory),
              relative(artifactPath), artifactPath.hasPrefix("project/") || artifactPath.hasPrefix("output/"),
              ["title", "package"].contains(kind),
              (requiredFiles ?? []).allSatisfy(relative),
              command.allSatisfy({ !$0.contains("\0") }) else {
            throw BuildError("The project definition has an invalid release, path, or input format.")
        }
        if kind == "title" {
            guard let titleID, match(titleID, "^[A-Za-z0-9_-]{1,32}$"), titleID == artifactName else {
                throw BuildError("A homebrew project must export a folder named for its title ID.")
            }
        } else if !artifactName.lowercased().hasSuffix(".pkg") {
            throw BuildError("A package project must export a .pkg file.")
        }
        if let dest = mediaDestination, !relative(dest) || dest.split(separator: "/").first?.lowercased() == "install.txt" {
            throw BuildError("Invalid game data destination.")
        }
        if (nupTitle != nil) != (nupVersion != nil) || nupTitle.map({ !match($0, "^[0-9A-Fa-f]{16}$") }) == true {
            throw BuildError("A NUP rule needs a 16-digit title ID and an update number.")
        }
        if let hash = n64SHA1, !match(hash, "^[0-9a-f]{40}$") { throw BuildError("Invalid N64 reference hash.") }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

enum AppFiles {
    static let identifier = "dev.mot1us.ps5-recomp-builder"
    static let supportURL = URL(string: "https://ko-fi.com/mot1us")!
    static let appURL = URL(string: "https://github.com/mot1us/ps5-recomp-builder-mac")!
    static let dockerURL = URL(string: "https://docs.docker.com/desktop/setup/install/mac-install/")!
    static var resources: URL { Bundle.main.resourceURL! }
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development" }
    static func directory(_ domain: FileManager.SearchPathDirectory) throws -> URL {
        let fm = FileManager.default
        let root: URL
        if let path = ProcessInfo.processInfo.environment["RECOMP_BUILDER_DATA"], !path.isEmpty {
            root = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(domain == .cachesDirectory ? "Cache" : "Support")
        } else {
            root = try fm.url(for: domain, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent(identifier)
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func catalog() throws -> [Project] {
        let data = try Data(contentsOf: resources.appendingPathComponent("projects.json"))
        var projects = try JSONDecoder().decode([Project].self, from: data)
        for project in projects { try project.check() }
        let custom = try directory(.applicationSupportDirectory).appendingPathComponent("Projects")
        let files = (try? FileManager.default.contentsOfDirectory(at: custom, includingPropertiesForKeys: nil)) ?? []
        for url in files.sorted(by: { $0.path < $1.path }) where url.pathExtension == "json" {
            let project = try readProject(url)
            if !projects.contains(where: { $0.id == project.id }) { projects.append(project) }
        }
        return projects
    }

    static func readProject(_ url: URL) throws -> Project {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? Int.max) <= 131_072 else {
            throw BuildError("Choose a project JSON file smaller than 128 KB.")
        }
        return try decodeProject(Data(contentsOf: url))
    }

    static func decodeProject(_ data: Data) throws -> Project {
        guard data.count <= 131_072 else { throw BuildError("The project definition is too large.") }
        let project = try JSONDecoder().decode(Project.self, from: data)
        try project.check()
        return project
    }

    static func add(_ project: Project) throws {
        let all = try catalog()
        if let known = all.first(where: { $0.id == project.id }) {
            guard known == project else { throw BuildError("A different project already uses that ID.") }
            return
        }
        let dir = try directory(.applicationSupportDirectory).appendingPathComponent("Projects")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try project.encoded().write(to: dir.appendingPathComponent(project.id + ".json"), options: .atomic)
    }

    static func repoSlug(_ text: String) throws -> String {
        var slug = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://github.com/", "github.com/"] where slug.lowercased().hasPrefix(prefix) {
            slug.removeFirst(prefix.count)
            break
        }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if slug.hasSuffix(".git") { slug.removeLast(4) }
        guard slug.range(of: "^[A-Za-z0-9-]+/[A-Za-z0-9_-][A-Za-z0-9_.-]*$", options: .regularExpression) != nil else {
            throw BuildError("Enter a GitHub repository link or owner/repository.")
        }
        return slug
    }
}
