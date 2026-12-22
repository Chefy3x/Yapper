import SwiftUI

@main
struct YapperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared
    @StateObject private var settings = AppState.shared.settings

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
                .environmentObject(state)
                .environmentObject(settings)
        } label: {
            MenuBarIcon()
                .environmentObject(state)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .frame(minWidth: 780, maxWidth: .infinity, minHeight: 580, maxHeight: .infinity)
                .environmentObject(state)
                .environmentObject(settings)
        }
        .windowResizability(.contentMinSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var miniPlayer: MiniPlayerController?
    private var onboarding: OnboardingController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Sampled first, before bootstrap or any store can persist a default: the probe for a
        // fresh install is "has Yapper ever written a preference".
        let isFirstRun = SettingsStore.looksLikeFirstRun()

        NSApp.setActivationPolicy(.accessory)
        AppState.shared.bootstrap()
        miniPlayer = MiniPlayerController(state: AppState.shared)
        onboarding = OnboardingController(state: AppState.shared, isFirstRun: isFirstRun)
        onboarding?.showIfNeeded()
        // Start Sparkle's scheduled update checks.
        _ = UpdaterService.shared
        explainRetiredVoice()
        LeftoverDebugText.deleteAtLaunch()
        explainDamagedFiles()
    }

    /// Someone's dictionary, snippets or history couldn't be read: say what happened to it.
    @MainActor private func explainDamagedFiles() {
        guard let notice = AppState.shared.damagedFiles else { return }
        RunLoop.main.perform {   // see explainRetiredVoice
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = notice.title
                alert.informativeText = notice.message
                alert.addButton(withTitle: "OK")
                if !notice.backups.isEmpty { alert.addButton(withTitle: "Show in Finder") }
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting(notice.backups)
                }
            }
        }
    }

    /// Once, for someone whose OpenAI voice was replaced: what changed, why, and where to change it.
    /// Asked again on the next launch until it's been answered.
    @MainActor private func explainRetiredVoice() {
        guard let name = AppState.shared.settings.retiredVoiceName else { return }
        // From the run loop, not a main-queue block: a modal opened inside one would stop the
        // queue the hotkeys run on until it closes.
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                let alert = NSAlert()
                alert.messageText = "Your reading voice has changed"
                alert.informativeText = RetiredOpenAIVoices.notice(voiceName: name)
                alert.addButton(withTitle: "OK")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
                AppState.shared.settings.retiredVoiceName = nil
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.formatter.shutdown()
    }
}
