import KelvinCore
import SwiftUI

/// Where the virtual camera stands, and the one thing to do next.
struct VirtualCameraCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var manager: ExtensionManager

    static let readmeURL = URL(string: "https://github.com/WillNeve/kelvin#virtual-camera")!

    var body: some View {
        let state = state
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(state.dot).frame(width: 7, height: 7)
                Text(state.title).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.bone)
                Spacer(minLength: 0)
            }
            Caption(text: state.message)
            if let action = state.action {
                PillButton(title: action.0, prominent: true, action: action.1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Brand.slate.opacity(0.6)))
    }

    private struct State {
        var dot: Color
        var title: String
        var message: String
        var action: (String, () -> Void)?
    }

    private var state: State {
        if model.virtualCamera.connected {
            return State(dot: Brand.live, title: "Kelvin Camera is ready",
                         message: "Choose “\(VirtualCamera.name)” as the camera in Zoom, Meet, FaceTime, OBS or any other app.")
        }
        switch manager.status {
        case .checking, .installed:
            return State(dot: Brand.ash, title: "Connecting to Kelvin Camera…",
                         message: "Waiting for the virtual camera to start.")
        case .notInstalled:
            return State(dot: Brand.ash, title: "Virtual camera not installed",
                         message: "Install Kelvin Camera so other apps can use this picture.",
                         action: ("Install Virtual Camera", manager.install))
        case .installing:
            return State(dot: Brand.amber, title: "Installing…", message: "macOS may ask for your permission.")
        case .needsApproval:
            return State(dot: Brand.amber, title: "Allow Kelvin Camera",
                         message: "Turn on Kelvin under System Settings › General › Login Items & Extensions › Camera Extensions.",
                         action: ("Open System Settings", manager.openSystemSettings))
        case .needsRestart:
            return State(dot: Brand.amber, title: "Restart to finish", message: "macOS will finish the change after a restart.")
        case .uninstalling:
            return State(dot: Brand.ash, title: "Removing virtual camera…", message: "")
        case .unavailable(let reason):
            return State(dot: Brand.ash, title: "Preview only", message: reason,
                         action: ("How to enable", { NSWorkspace.shared.open(Self.readmeURL) }))
        case .failed(let reason):
            return State(dot: Brand.alert, title: "Couldn't install", message: reason,
                         action: ("Try Again", manager.install))
        }
    }
}

// MARK: Profiles

struct ProfileBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let active = model.activeProfile
        let edited = model.activeProfileEdited
        HStack(spacing: 8) {
            Menu {
                ForEach(model.profiles) { profile in
                    Toggle(profile.name, isOn: Binding(get: { profile.id == model.activeProfileID }, set: { _ in model.loadProfile(profile.id) }))
                }
                if !model.profiles.isEmpty { Divider() }
                Button("New Profile from Current Look…", action: model.beginCreatingProfile)
                if let active {
                    Button("Save to “\(active.name)”", action: model.saveToActiveProfile).disabled(!edited)
                    Button("Rename “\(active.name)”…", action: model.beginRenamingProfile)
                    Button("Delete “\(active.name)”…") { model.confirmingProfileDelete = true }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(Brand.ash)
                    Text(active?.name ?? "No profile")
                        .foregroundStyle(active == nil ? Brand.ash : Brand.bone)
                        .lineLimit(1)
                    if edited { Text("Edited").foregroundStyle(Brand.ash) }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Brand.ash)
                }
                .font(Brand.value)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Brand.slate))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)

            if edited {
                PillButton(title: "Save", prominent: true, action: model.saveToActiveProfile)
            }
        }
        .alert(model.profilePrompt == .create ? "New profile" : "Rename profile", isPresented: Binding(
            get: { model.profilePrompt != nil }, set: { if !$0 { model.profilePrompt = nil } }
        )) {
            TextField("Name", text: $model.profileNameDraft)
            Button(model.profilePrompt == .create ? "Create" : "Rename", action: model.commitProfilePrompt)
            Button("Cancel", role: .cancel) {}
        } message: {
            if model.profilePrompt == .create { Text("Saves the current framing and adjustments under this name. Profiles work with any camera.") }
        }
        .confirmationDialog("Delete “\(active?.name ?? "")”?", isPresented: $model.confirmingProfileDelete) {
            Button("Delete Profile", role: .destructive, action: model.deleteActiveProfile)
        } message: {
            Text("The current picture stays as it is.")
        }
    }
}
