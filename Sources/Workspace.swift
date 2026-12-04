import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
final class Workspace: ObservableObject {
    @Published var projects: [Project] = []
    @Published var selectedID = "" { didSet { if oldValue != selectedID { gameFile = nil; result = nil; progress = nil; status = "Ready"; lines.removeAll() } } }
    @Published var gameFile: URL? { didSet { if gameFile != oldValue { resetResult() } } }
    @Published var destination = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first! {
        didSet { if destination != oldValue { resetResult() } }
    }
    @Published var model = "base" { didSet { if model != oldValue { resetResult() } } }
    @Published var busy = false
    @Published var status = "Ready"
    @Published var progress: Double?
    @Published var lines: [String] = []
    @Published var result: URL?
    @Published var errorText: String?
    var engine: BuildEngine?
    var finishQuit = false
    var selected: Project? { projects.first(where: { $0.id == selectedID }) }
    var games: [String] {
        var seen = Set<String>()
        return projects.map(\.game).filter { seen.insert($0).inserted }
    }

    init() {
        do { projects = try AppFiles.catalog(); selectedID = projects.first?.id ?? "" }
        catch { errorText = error.localizedDescription }
    }

    private func resetResult() {
        result = nil
        progress = nil
        status = "Ready"
        lines.removeAll()
    }

    func chooseGame() {
        guard let project = selected else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose your game file"
        panel.allowedContentTypes = project.extensions.map { UTType(filenameExtension: $0) ?? .data }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { gameFile = url }
    }

    func chooseOutput() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder or USB drive"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = destination
        if panel.runModal() == .OK, let url = panel.url { destination = url }
    }

    func add(_ project: Project) throws {
        try AppFiles.add(project)
        projects = try AppFiles.catalog()
        selectedID = project.id
    }

    func build() {
        guard !busy, let project = selected, let gameFile else { return }
        busy = true; result = nil; errorText = nil; progress = nil
        lines.removeAll(); status = "Starting"
        let engine = BuildEngine { [weak self] line in
            DispatchQueue.main.async { self?.receive(line) }
        }
        self.engine = engine
        let output = destination, console = model
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try engine.build(project, game: gameFile, to: output, model: console) }
            DispatchQueue.main.async {
                self.busy = false; self.engine = nil; self.progress = nil
                switch outcome {
                case .success(let url): self.result = url; self.status = "Ready to transfer"
                case .failure(let error):
                    self.status = error.localizedDescription.hasPrefix("Build cancelled") ? "Cancelled" : "Build stopped"
                    self.lines.append(error.localizedDescription)
                    if self.status != "Cancelled" { self.errorText = error.localizedDescription }
                }
                if self.finishQuit { NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
    }

    private func receive(_ line: String) {
        lines.append(line)
        if lines.count > 250 { lines.removeFirst(lines.count - 250) }
        if line.hasPrefix("==> ") { status = String(line.dropFirst(4)); progress = nil }
        else if line.hasPrefix("@@step ") { status = line.split(separator: " ").dropFirst(3).joined(separator: " "); progress = nil }
        else if line.hasPrefix("@@progress ") {
            let ns = line.split(separator: " ").dropFirst().compactMap { Double($0) }
            if ns.count == 2 && ns[1] > 0 { progress = ns[0] / ns[1]; status = "Compiling \(Int(ns[0])) of \(Int(ns[1])) files" }
        } else if line.hasPrefix("["), let range = line.range(of: #"[0-9]+/[0-9]+"#, options: .regularExpression) {
            let ns = line[range].split(separator: "/").compactMap { Double($0) }
            if ns.count == 2 && ns[1] > 0 { progress = ns[0] / ns[1]; status = "Compiling \(Int(ns[0])) of \(Int(ns[1])) files" }
        } else if ["Preparing ", "Downloading ", "Reading your ", "Starting local ", "Running ", "Adding your ",
                   "Saving ", "Checking the selected", "Copying game data"].contains(where: { line.hasPrefix($0) }) {
            progress = nil; status = line
        }
    }
}

struct MainWindow: View {
    @ObservedObject var state: Workspace
    @State private var adding = false
    @State private var showLog = false
    @State private var showInstall = false
    @State private var hoverDrop = false
    let mint = Color(red: 0.14, green: 0.56, blue: 0.46)

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Projects", systemImage: "square.stack.3d.up").font(.headline).padding(.horizontal, 16).padding(.top, 18)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(state.games, id: \.self) { game in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(game).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8)
                                ForEach(state.projects.filter { $0.game == game }) { project in
                                    Button { state.selectedID = project.id } label: {
                                        HStack(spacing: 7) {
                                            Image(systemName: project.command.isEmpty ? "shippingbox" : "hammer")
                                            Text(project.name).font(.body.weight(state.selectedID == project.id ? .semibold : .regular))
                                            Spacer()
                                        }
                                        .padding(.horizontal, 9).padding(.vertical, 8)
                                        .background(RoundedRectangle(cornerRadius: 7).fill(state.selectedID == project.id ? mint.opacity(0.19) : Color.clear))
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain).disabled(state.busy)
                                }
                            }
                        }
                    }.padding(.horizontal, 8)
                }
                Spacer(minLength: 0)
                Divider()
                Button { adding = true } label: { Label("Add Project…", systemImage: "plus") }
                    .buttonStyle(.borderless).padding(.horizontal, 16).padding(.bottom, 13).disabled(state.busy)
            }
            .frame(width: 199).background(.bar)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                if let project = state.selected {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 21) {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(project.name).font(.custom("BarlowSemiCondensed-SemiBold", size: 35))
                                    Text("v" + project.version).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Link(project.repository, destination: project.repositoryURL).font(.callout)
                                Text(project.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Game file").font(.headline)
                                Button { state.chooseGame() } label: {
                                    HStack(spacing: 11) {
                                        Image(systemName: "doc.badge.plus").font(.title2).foregroundStyle(mint)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(state.gameFile?.lastPathComponent ?? "Choose or drop your game file")
                                                .font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle)
                                            Text(project.inputHint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                    }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 9).fill(mint.opacity(hoverDrop ? 0.18 : 0.055)))
                                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(mint.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: state.gameFile == nil ? [5, 4] : [])))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(state.busy)
                                .onDrop(of: [.fileURL], isTargeted: $hoverDrop) { providers in
                                    guard !state.busy, let first = providers.first else { return false }
                                    first.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                                        guard let data, let file = URL(dataRepresentation: data, relativeTo: nil) else { return }
                                        DispatchQueue.main.async {
                                            guard !state.busy, state.selected?.id == project.id else { return }
                                            if project.extensions.contains(file.pathExtension.lowercased()) { state.gameFile = file }
                                            else { state.errorText = project.inputHint }
                                        }
                                    }
                                    return true
                                }
                            }
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Save transfer folder to").font(.headline)
                                HStack {
                                    Image(systemName: "folder").foregroundStyle(.secondary)
                                    Text(state.destination.path).lineLimit(1).truncationMode(.middle).help(state.destination.path)
                                    Spacer()
                                    Button("Choose…") { state.chooseOutput() }.disabled(state.busy)
                                }.padding(.horizontal, 12).padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                            }
                            if project.hasModelChoice {
                                Picker("Console", selection: $state.model) {
                                    Text("PS5 / Slim").tag("base"); Text("PS5 Pro").tag("pro")
                                }.pickerStyle(.segmented).disabled(state.busy)
                            }
                            if !project.preparesRelease && BuildEngine.dockerBinary == nil {
                                HStack { Text("Docker Desktop is required for the local build.").font(.callout); Link("Get Docker Desktop", destination: AppFiles.dockerURL) }
                            }
                            if !state.lines.isEmpty {
                                DisclosureGroup("Build log", isExpanded: $showLog) {
                                    ScrollViewReader { proxy in
                                        ScrollView {
                                            Text(state.lines.joined(separator: "\n")).font(.system(size: 10, design: .monospaced))
                                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                            Color.clear.frame(height: 1).id("end")
                                        }.frame(height: 120).onChange(of: state.lines.last) { _ in proxy.scrollTo("end") }
                                    }
                                }.font(.callout)
                            }
                        }.padding(25).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 9) {
                        if state.busy {
                            if let value = state.progress { ProgressView(value: value).tint(mint) }
                            else { ProgressView().progressViewStyle(.linear).tint(mint) }
                        }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Label(state.status, systemImage: state.result == nil ? "gearshape.2" : "checkmark.circle.fill")
                                    .font(.callout.weight(.medium)).lineLimit(2)
                                if !state.busy && state.result == nil {
                                    Text(project.kind == "title" ? "Output · PS5 homebrew folder" : "Output · Installable package")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if state.busy {
                                Button("Cancel") { state.status = "Cancelling…"; state.engine?.cancel() }
                            } else if let result = state.result {
                                Button("Install steps") { showInstall = true }
                                Button("Show in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: result.path) }.buttonStyle(.borderedProminent)
                            } else {
                                Button(project.action) { state.build() }.buttonStyle(.borderedProminent).controlSize(.large)
                                    .disabled(state.gameFile == nil).keyboardShortcut(.defaultAction)
                            }
                        }
                    }.padding(.horizontal, 24).padding(.vertical, 14)
                } else { Text("Choose a project").padding() }
            }.frame(maxWidth: .infinity)
        }
        .tint(mint)
        .frame(minWidth: 740, minHeight: 510)
        .sheet(isPresented: $adding) { AddProjectSheet(state: state) }
        .sheet(isPresented: $showInstall) {
            if let project = state.selected {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Install on your PS5").font(.title2.bold())
                    Text(project.install).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    Button("Done") { showInstall = false }.keyboardShortcut(.defaultAction)
                }.padding(24).frame(width: 440)
            }
        }
        .alert("PS5 Recomp Builder", isPresented: Binding(get: { state.errorText != nil }, set: { if !$0 { state.errorText = nil } })) {
            Button("OK") { state.errorText = nil }
        } message: { Text(String((state.errorText ?? "").suffix(900))) }
    }
}

struct AddProjectSheet: View {
    @ObservedObject var state: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var problem = ""
    @State private var loading = false
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Add a project").font(.title2.bold())
            Text("Choose a project definition, or enter a GitHub repository that provides ps5-recomp.json.").font(.callout).foregroundStyle(.secondary)
            TextField("github.com/owner/project", text: $link).textFieldStyle(.roundedBorder)
            if !problem.isEmpty { Text(problem).font(.callout).foregroundStyle(.red) }
            HStack {
                Button("Choose JSON…") {
                    let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do { try state.add(AppFiles.readProject(url)); dismiss() } catch { problem = error.localizedDescription }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add") { Task { await addLink() } }.disabled(link.isEmpty || loading).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 450).disabled(loading)
    }

    @MainActor private func addLink() async {
        loading = true; defer { loading = false }
        do {
            let slug = try AppFiles.repoSlug(link)
            if let known = state.projects.first(where: { $0.repository.lowercased() == slug.lowercased() }) {
                state.selectedID = known.id; dismiss(); return
            }
            let url = URL(string: "https://raw.githubusercontent.com")!.appendingPathComponent(slug + "/HEAD/ps5-recomp.json")
            let (bytes, reply) = try await URLSession.shared.bytes(from: url)
            guard (reply as? HTTPURLResponse)?.statusCode == 200 else { throw BuildError("This repository needs a ps5-recomp.json project definition.") }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 131_072 else { throw BuildError("The project definition is too large.") }
                data.append(byte)
            }
            let project = try AppFiles.decodeProject(data)
            guard project.repository.lowercased() == slug.lowercased() else { throw BuildError("The definition names a different release repository.") }
            try state.add(project); dismiss()
        } catch { problem = error.localizedDescription }
    }
}

struct AboutView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("PS5 Recomp Builder").font(.custom("BarlowSemiCondensed-SemiBold", size: 30))
            Text("Version " + AppFiles.version).font(.callout).foregroundStyle(.secondary)
            Text("Each project’s authors supply its game port and build tools. This app prepares your personal PS5 output on your Mac.")
            Link("Source and project credits", destination: AppFiles.appURL)
            Link("Support mot1us on Ko-fi", destination: AppFiles.supportURL)
        }.padding(24).frame(width: 400)
    }
}
