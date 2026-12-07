import AppKit
import FactoryCore
import SwiftUI

@main
struct SoftwareFactoryApp: App {
    @NSApplicationDelegateAdaptor(FactoryAppDelegate.self) private var appDelegate
    @StateObject private var workspace = Workspace()

    var body: some Scene {
        WindowGroup("Software Factory") {
            FactoryWindow()
                .environmentObject(workspace)
                .frame(minWidth: 900, minHeight: 570)
                .preferredColorScheme(.light)
                .task { await workspace.refreshLogin() }
        }
        .defaultSize(width: 1220, height: 780)
    }
}

@MainActor
final class FactoryAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // A SwiftPM executable launched from Terminal can start without a regular activation policy.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.activate()
    }
}

enum FactoryColor {
    static let canvas = Color(red: 0.988, green: 0.974, blue: 0.949)
    static let paper = Color(red: 1, green: 0.995, blue: 0.983)
    static let accent = Color(red: 0.49, green: 0.35, blue: 0.69)
    static let accentDeep = Color(red: 0.29, green: 0.19, blue: 0.47)
    static let ink = Color(red: 0.16, green: 0.15, blue: 0.17)
    static let secondary = Color(red: 0.36, green: 0.34, blue: 0.38)
    static let line = Color(red: 0.86, green: 0.83, blue: 0.80)
    static let lavender = Color(red: 0.87, green: 0.81, blue: 0.98)
    static let sage = Color(red: 0.81, green: 0.90, blue: 0.80)
    static let peach = Color(red: 0.99, green: 0.85, blue: 0.77)
    static let branchFills = [lavender, sage, peach]
    static let branchLines = [
        Color(red: 0.63, green: 0.54, blue: 0.75),
        Color(red: 0.49, green: 0.63, blue: 0.45),
        Color(red: 0.76, green: 0.52, blue: 0.38)
    ]
}

struct FactoryWindow: View {
    @EnvironmentObject private var workspace: Workspace
    @State private var projectSetup = false
    @State private var codexSetup = false
    @State private var pendingBuild: UUID?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if let error = workspace.storageError { message(error, retry: false) }
            if let notice = workspace.notice { message(notice, retry: workspace.hasRetry) }
            HStack(spacing: 0) {
                if let map = workspace.current {
                    MapCanvas(map: map)
                        .id(map.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let reviewedMap = workspace.reviewedMap {
                    Divider()
                    SpecPanel(map: reviewedMap, snapshot: workspace.reviewedBuild?.specification)
                        .frame(width: 330)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                Divider()
                Board(start: start)
                    .frame(width: 240)
            }
        }
        .foregroundStyle(FactoryColor.ink)
        .tint(FactoryColor.accentDeep)
        .background(FactoryColor.paper)
        .sheet(isPresented: $codexSetup) {
            CodexSettingsView(settings: workspace.codexSettings, onSave: workspace.setCodexSettings)
        }
        .sheet(isPresented: $projectSetup, onDismiss: { pendingBuild = nil }) {
            ProjectSetup(project: workspace.data.project) { project in
                workspace.setProject(project)
                if let pendingBuild { workspace.start(map: pendingBuild) }
            }
        }

    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 31, height: 31)
                    .background(
                        LinearGradient(colors: [FactoryColor.accent, FactoryColor.accentDeep],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .accessibilityHidden(true)
                Text("Software Factory")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
            }
            Divider().frame(height: 18)
            Menu {
                Button("New map") { workspace.newMap() }
                Divider()
                ForEach(workspace.data.maps) { map in
                    Button(map.idea.isEmpty ? "Untitled map" : map.idea) { workspace.open(map.id) }
                }
            } label: {
                Text(workspace.current?.idea.isEmpty == false ? workspace.current?.idea ?? "Maps" : "Maps")
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: 260)
            .clipped()

            Spacer()
            if workspace.aiBusy || workspace.signingIn {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(workspace.signingIn ? "Signing in" : "Waiting for Codex")
            }
            if workspace.aiBusy {
                Button("Cancel request") { workspace.cancelRequest() }
            }
            if !workspace.signedIn {
                Button("Sign in with ChatGPT") { workspace.signIn() }.disabled(workspace.signingIn)
            } else {
                Menu {
                    Button("Sign in again") { workspace.signIn() }
                    Button("Check sign-in status") { Task { await workspace.refreshLogin() } }
                } label: {
                    Label("ChatGPT connected", systemImage: "checkmark.circle")
                        .font(.caption)
                }
                .disabled(workspace.signingIn)
                .fixedSize()
            }
            Button { codexSetup = true } label: {
                Label("Codex settings", systemImage: "slider.horizontal.3")
            }
            Button { projectSetup = true } label: {
                Label("Project settings", systemImage: "folder")
                    .labelStyle(.iconOnly)
            }
            .help("Project settings")
        }
        .padding(.horizontal, 18)
        .frame(height: 56)
    }

    private func message(_ text: String, retry: Bool) -> some View {
        HStack {
            Image(systemName: "exclamationmark.circle")
            Text(text).lineLimit(4).textSelection(.enabled)
            Spacer()
            if retry { Button("Retry") { workspace.retryRequest() }.disabled(workspace.aiBusy) }
            if workspace.notice != nil {
                Button { workspace.closeNotice() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Dismiss message")
            }
        }
        .padding(10)
        .background(FactoryColor.peach)
    }

    private func start(_ map: UUID) {
        if workspace.data.project == nil {
            pendingBuild = map
            projectSetup = true
        } else {
            workspace.start(map: map)
        }
    }
}
