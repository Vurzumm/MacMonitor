import Foundation

enum Kind: String { case app = "Apps and their helpers", system = "macOS system processes", other = "Other background processes" }
enum Resource: String, Codable, Hashable {
    case camera = "Camera", microphone = "Microphone", input = "Audio input"
}
enum Visibility: String {
    case visible = "Window visible", noWindow = "No visible window", exited = "App exited · Helper running"
    case unknown = "Window status unknown", service = "Background service"
    var closed: Bool { self == .noWindow || self == .exited }
}

struct Member: Identifiable {
    var id: TaskID
    var parent: Int32
    var name: String
    var path: String
    var cpu: Double?
    var memory: UInt64?
    var signer: Signer
    var main: Bool
    var audio: Resource?
    var uid: UInt32? = nil
}

struct Watch: Identifiable, Codable, Hashable {
    let path: String
    let name: String
    let stamp: String?
    var id: String { path }
    func matches(_ g: AppGroup) -> Bool {
        path == g.id || (stamp != nil && g.signer.trusted && stamp == g.signer.stamp && g.kind == .app)
    }
}

struct AppGroup: Identifiable {
    var id: String
    var name: String
    var kind: Kind
    var signer: Signer
    var members: [Member]
    var visibility: Visibility
    var front: Bool
    var screens: [CaptureReport] = []
    // The identity lookup has not finished. Unknown for now is not the same
    // as unverified, so no identity or access concern can be raised yet.
    var checking = false
    var hasFrames: Bool { screens.contains { $0.state == .frames } }
    var isAssistant: Bool {
        guard kind == .app else { return false }
        return ["com.openai.chat","com.anthropic.claudefordesktop","com.openai.codex","com.openai.sky.cuaservice"].contains(signer.identifier.lowercased()) ||
            ["chatgpt","codex","claude","cursor","copilot","gemini","perplexity","granola","rewind","otter","wispr flow"].contains(name.lowercased())
    }
    var primary: Member? { members.first(where: \.main) }
    var input: Set<Resource> { Set(members.compactMap(\.audio)) }
    var cpu: Double? {
        let values = members.compactMap(\.cpu)
        return values.isEmpty ? nil : values.reduce(0,+)
    }
    var memory: UInt64? {
        let values = members.compactMap(\.memory)
        return values.isEmpty ? nil : values.reduce(0,+)
    }
    var partial: Bool { members.contains { $0.cpu == nil || $0.memory == nil } }
    var watch: Watch { Watch(path:id, name:name, stamp: signer.trusted ? signer.stamp : nil) }
    var evidenceKey: String {
        if signer.trusted && !signer.identifier.isEmpty { return signer.stamp }
        return name + "|" + signer.identifier
    }
    var helperOnly: Bool { kind == .app && primary == nil }
    var descriptor: String {
        if kind == .system { return Guide.system[name] ?? "A component of macOS" }
        if checking { return "Checking identity…" }
        if kind == .other { return "Owner unknown" }
        if helperOnly && visibility != .exited { return "Helper only · Main app absent" }
        return (signer.apple ? "Apple app · " : "") + (front ? "In use" : visibility.rawValue)
    }
    func highUsage(pressure: Bool) -> Bool {
        (cpu ?? 0) >= 80 || (pressure && (memory ?? 0) >= 1_073_741_824)
    }
    var capability: String? {
        guard kind == .app else { return nil }
        return (signer.trusted ? Guide.catalog[signer.identifier.lowercased()] : nil) ??
            Guide.hints[name.lowercased()].map { "Possible \($0) based on name. Check the developer and permissions." }
    }
    func warning(watches: [Watch]) -> String? {
        guard !checking else { return nil }
        if let watch = watches.first(where: { $0.path == id }), let stamp = watch.stamp, stamp != signer.stamp {
            return signer.trusted ? "The signed identity at this watched location changed. Check the publisher before trusting it." :
                "The previous developer identity at this watched location could not be confirmed."
        }
        if kind != .system && !signer.apple && Guide.system[name] != nil && !id.hasPrefix("/System/") {
            return "A process has a system name but its Apple identity is unverified. Inspect its location."
        }
        let location = primary?.path ?? id
        if !signer.trusted && (location.hasPrefix("/private/tmp/") || location.contains("/Downloads/")) {
            return "Unverified publisher in a temporary or downloads folder. Review the executable before relying on it."
        }
        return nil
    }
    var backgroundConcern: String? {
        guard !checking, screens.isEmpty, !front || visibility.closed, let capability else { return nil }
        let activity = visibility.closed ? visibility.rawValue : "Running in the background"
        return capability + " " + activity + ". Screen capture is unverified."
    }
    func identityLevel(_ watches: [Watch]) -> String {
        if checking { return "Checking identity" }
        if warning(watches:watches) != nil { return "Review identity" }
        return signer.trusted ? "Signed identity" : "Identity uncertain"
    }
    var privacyLevel: String {
        if hasFrames { return "Likely screen capture" }
        if !screens.isEmpty && input.isEmpty { return "Screen stream suspended" }
        if !input.isEmpty { return visibility.closed ? "Elevated · input after closing" : "Input observed" }
        if backgroundConcern != nil { return "Review privacy access" }
        return "No active input identified"
    }
}

enum Guide {
    static let system = [
        "WindowServer":"Draws and arranges windows on the display", "kernel_task":"Manages core system work and hardware",
        "mds":"Indexes files for Spotlight search", "mds_stores":"Stores Spotlight search indexes",
        "mdworker_shared":"Reads file information for Spotlight", "launchd":"Starts and supervises background services",
        "coreaudiod":"Routes audio between apps and devices", "bluetoothd":"Manages Bluetooth devices",
        "powerd":"Manages power and sleep", "loginwindow":"Manages your sign-in session",
        "Finder":"Shows files and folders", "Dock":"Manages the Dock and desktop spaces",
        "runningboardd":"Manages app lifecycles", "tccd":"Handles privacy permission requests",
        "syspolicyd":"Checks software against Mac security policies", "cfprefsd":"Maintains app preferences",
        "NotificationCenter":"Displays notifications", "ControlCenter":"Manages menu bar controls",
        "distnoted":"Delivers messages between processes", "logd":"Collects system logs",
        "backupd":"Runs Time Machine backups", "bird":"Synchronizes iCloud documents",
        "trustd":"Checks digital certificates", "sharingd":"Supports sharing and AirDrop",
        "securityd":"Supports keychain and security services", "fseventsd":"Tracks filesystem changes",
        "usbd":"Manages USB connections", "airportd":"Manages Wi-Fi connections",
        "nsurlsessiond":"Handles background transfers for apps", "sandboxd":"Reports sandbox restrictions",
        "cloudd":"Synchronizes information through iCloud", "locationd":"Provides location services",
        "suggestd":"Provides suggestions and search results", "sysmond":"Supplies system performance statistics",
        "apsd":"Receives push notifications", "fontd":"Manages fonts", "diskarbitrationd":"Manages connected disks"
    ]
    // Local review hints. A product match never creates an active capture event.
    static let catalog = [
        "com.openai.sky.cuaservice":"Computer Use helper. It may access windows during desktop automation.",
        "com.openai.chat":"AI assistant. Work with Apps can access supported app content with permission.",
        "com.anthropic.claudefordesktop":"AI assistant. Review access to other apps and screen controls.",
        "com.openai.codex":"AI development tool. Review automation and file access.",
        "com.obsproject.obs-studio":"Streaming and recording software with screen capture features.",
        "us.zoom.xos":"Meeting software with camera, audio and screen sharing features.",
        "com.microsoft.teams2":"Meeting software with audio and screen sharing features.",
        "com.teamviewer.teamviewer":"Remote access software. Review remote control permissions.",
        "com.apple.screensharing":"Remote desktop software. Check active connections.",
        "com.anydesk.anydesk":"Remote access software. Review remote control permissions."
    ]
    static let hints = ["chatgpt":"AI assistant", "claude":"AI assistant", "rewind":"screen history tool",
        "granola":"meeting assistant", "obs":"screen recording tool", "anydesk":"remote access tool",
        "screen studio":"screen recording tool","teamviewer":"remote access tool","otter":"meeting assistant",
        "cursor":"AI editor","wispr flow":"dictation assistant","codex":"AI development tool"]
}

struct Sample {
    var capture = CaptureSnapshot()
    var time = Date()
    var uptime = ProcessInfo.processInfo.systemUptime
    var groups: [AppGroup] = []
    var camera: Bool?
    var audioAvailable = true
    var unknownInput = false
    var pressure = false
    var pressureAvailable = true
    var windowsAvailable = true
    var processAvailable = true
    var total: Int { groups.reduce(0) { $0 + $1.members.count } }
}

extension Double {
    var percent: String { String(format: "%.1f%%",self) }
}
extension UInt64 {
    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(clamping: self), countStyle: .memory) }
}
