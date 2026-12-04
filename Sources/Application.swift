import SwiftUI
import AppKit
import CoreText

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var workspace: Workspace?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let workspace = Self.workspace, workspace.busy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Cancel the build and quit?"
        alert.informativeText = "Completed compiler work will be available when you build from the same game file again."
        alert.addButton(withTitle: "Keep Building"); alert.addButton(withTitle: "Cancel Build and Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        workspace.finishQuit = true; workspace.engine?.cancel()
        return .terminateLater
    }
}

struct BuilderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var workspace = Workspace()
    var body: some Scene {
        Window("PS5 Recomp Builder", id: "workspace") {
            MainWindow(state: workspace).onAppear { AppDelegate.workspace = workspace }
        }.defaultSize(width: 810, height: 565)
        Settings { AboutView() }
    }
}

@main
struct Entry {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let font = AppFiles.resources.appendingPathComponent("Fonts/BarlowSemiCondensed-SemiBold.ttf")
        CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
        if args.first == "--version" { print(AppFiles.version); return }
        if args.first == "--list-projects" || args.first == "--build" {
            do {
                let projects = try AppFiles.catalog()
                if args.first == "--list-projects" {
                    for p in projects { print("\(p.id)\t\(p.game)\t\(p.version)\t\(p.kind)") }
                    return
                }
                guard args.count == 4 || args.count == 5 else {
                    throw BuildError("Usage: RecompBuilder --build PROJECT_ID_OR_JSON GAME_FILE OUTPUT_DIRECTORY [base|pro]")
                }
                let project: Project
                if let known = projects.first(where: { $0.id == args[1] }) { project = known }
                else { project = try AppFiles.readProject(URL(fileURLWithPath: args[1])) }
                let engine = BuildEngine { print($0); fflush(stdout) }
                let url = try engine.build(project, game: URL(fileURLWithPath: args[2]), to: URL(fileURLWithPath: args[3]), model: args.count == 5 ? args[4] : "base")
                print(url.path)
            } catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
            return
        }
        BuilderApp.main()
    }
}
