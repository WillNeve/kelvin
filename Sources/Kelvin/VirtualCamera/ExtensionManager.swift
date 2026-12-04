import AppKit
import KelvinCore
import Security
import SystemExtensions
import os

private let log = Logger(subsystem: "Kelvin", category: "extension")

/// Installs, checks and removes the camera extension through the SystemExtensions framework.
final class ExtensionManager: NSObject, ObservableObject {
    enum Status: Equatable {
        case checking
        case notInstalled
        case installing
        /// Installed, waiting for the person to allow it in System Settings.
        case needsApproval
        case installed
        case needsRestart
        case uninstalling
        /// This build can't install it; the string says why and what to do.
        case unavailable(String)
        case failed(String)
    }

    @Published private(set) var status: Status = .checking

    let extensionIdentifier: String

    override init() {
        let appID = Bundle.main.bundleIdentifier ?? "com.willneve.kelvin"
        extensionIdentifier = VirtualCamera.extensionBundleIdentifier(appBundleIdentifier: appID)
        super.init()
        if let reason = Self.reasonInstallIsImpossible() {
            status = .unavailable(reason)
        }
    }

    /// Checked up front so the UI can explain instead of offering a button that can only fail.
    static func reasonInstallIsImpossible() -> String? {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            return "Run Kelvin from its app bundle (make run) to use the virtual camera."
        }
        guard hasEntitlement("com.apple.developer.system-extension.install") else {
            return "This build isn't signed with an Apple developer team, so macOS won't load the virtual camera. Everything else works. See “Virtual camera” in the README to sign your own build."
        }
        return nil
    }

    var isInApplicationsFolder: Bool {
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        return path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    private static func hasEntitlement(_ name: String) -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return (SecTaskCopyValueForEntitlement(task, name as CFString, nil) as? Bool) == true
    }

    // MARK: Requests

    func refresh() {
        if case .unavailable = status { return }
        submit(.propertiesRequest(forExtensionWithIdentifier: extensionIdentifier, queue: .main))
    }

    func install() {
        if case .unavailable = status { return }
        guard isInApplicationsFolder else {
            status = .failed("Move Kelvin to your Applications folder first: macOS only installs camera extensions from there.")
            return
        }
        status = .installing
        submit(.activationRequest(forExtensionWithIdentifier: extensionIdentifier, queue: .main))
    }

    func uninstall() {
        if case .unavailable = status { return }
        status = .uninstalling
        submit(.deactivationRequest(forExtensionWithIdentifier: extensionIdentifier, queue: .main))
    }

    /// The virtual camera turning up is proof enough that it's installed and allowed.
    func noteVirtualCameraPresent() {
        switch status {
        case .checking, .notInstalled, .installing, .needsApproval, .failed: status = .installed
        default: break
        }
    }

    func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
        NSWorkspace.shared.open(url)
    }

    private func submit(_ request: OSSystemExtensionRequest) {
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }
}

extension ExtensionManager: OSSystemExtensionRequestDelegate {
    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        log.info("replacing extension \(existing.bundleShortVersion) with \(ext.bundleShortVersion)")
        return .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        status = .needsApproval
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        if status == .uninstalling {
            status = result == .willCompleteAfterReboot ? .needsRestart : .notInstalled
        } else {
            status = result == .willCompleteAfterReboot ? .needsRestart : .installed
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        log.error("extension request failed: \(error.localizedDescription)")
        status = .failed(Self.explain(error))
    }

    func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        let current = properties.filter { !$0.isUninstalling }
        guard status == .checking || status == .notInstalled || status == .installed || status == .needsApproval else { return }
        if current.contains(where: \.isEnabled) {
            status = .installed
        } else if current.contains(where: \.isAwaitingUserApproval) {
            status = .needsApproval
        } else {
            status = .notInstalled
        }
    }

    private static func explain(_ error: Error) -> String {
        guard let code = (error as? OSSystemExtensionError)?.code else { return error.localizedDescription }
        switch code {
        case .unsupportedParentBundleLocation:
            return "Move Kelvin to your Applications folder, then try again."
        case .missingEntitlement, .codeSignatureInvalid, .validationFailed:
            return "macOS rejected the extension's signature. Rebuild with your team ID and provisioning profiles (see the README)."
        case .extensionNotFound:
            return "This copy of Kelvin doesn't contain the camera extension. Rebuild it with make."
        case .forbiddenBySystemPolicy:
            return "The extension was blocked by system policy (for example, a device management profile)."
        case .requestCanceled, .requestSuperseded:
            return "The request was cancelled."
        case .authorizationRequired:
            return "macOS needs your permission. Try again and approve the prompt."
        default:
            return error.localizedDescription
        }
    }
}
