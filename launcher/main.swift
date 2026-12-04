// SPDX-License-Identifier: GPL-2.0-or-later
// GenshinBiliMac — 原神 B服 Apple Silicon 原生启动器（基于 Husk 兼容层）

import AppKit
import Darwin
import Metal
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Models

enum RenderBackend: String, CaseIterable, Identifiable {
    case vulkan = "vulkan"
    case vulkanCompat = "vulkan-compat"
    case angleExperimental = "angle-experimental"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .vulkan:            return "Vulkan 1.2 (MoltenVK → Metal · 推荐高画质)"
        case .vulkanCompat:      return "Vulkan 兼容（关闭零拷贝 · 兼容备用）"
        case .angleExperimental: return "OpenGL ES 3.0 (ANGLE → Metal · 实验性，首次编译慢)"
        }
    }
    var shortName: String {
        switch self {
        case .vulkan:            return "Vulkan / Metal"
        case .vulkanCompat:      return "Vulkan 兼容"
        case .angleExperimental: return "ANGLE 实验性"
        }
    }
}

enum ResolutionOption: String, CaseIterable, Identifiable {
    case p720   = "1280x720"
    case p810   = "1440x810"
    case p900   = "1600x900"
    case p1080  = "1920x1080"
    case p1440  = "2560x1440"
    case custom = "custom"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .p720:   return "1280 × 720 (720p)"
        case .p810:   return "1440 × 810 (16:9)"
        case .p900:   return "1600 × 900 (900p)"
        case .p1080:  return "1920 × 1080 (1080p)"
        case .p1440:  return "2560 × 1440 (2K)"
        case .custom: return "自定义分辨率"
        }
    }
    var size: (Int, Int)? {
        switch self {
        case .p720:   return (1280, 720)
        case .p810:   return (1440, 810)
        case .p900:   return (1600, 900)
        case .p1080:  return (1920, 1080)
        case .p1440:  return (2560, 1440)
        case .custom: return nil
        }
    }
}

enum GenshinTab: String, CaseIterable, Identifiable {
    case home        = "启动游戏"
    case settings    = "画质与操控"
    case diagnostics = "数据与日志"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home:        return "sparkles"
        case .settings:    return "slider.horizontal.3"
        case .diagnostics: return "externaldrive.fill"
        }
    }
}

enum ApkValidation: Equatable {
    case none
    case checking
    case validBilibili(version: String?, versionCode: Int?)
    case validOtherGenshin(packageName: String?, version: String?)
    case invalid(reason: String)

    var badgeText: String {
        switch self {
        case .none:
            return "未选择安装包"
        case .checking:
            return "正在校验安装包..."
        case .validBilibili(let v, let code):
            if let v, let code {
                return "已校验 · 原神 B服 v\(v) (\(code)) · ARM64"
            } else if let v {
                return "已校验 · 原神 B服 v\(v) (ARM64)"
            }
            return "已校验 · 原神 B服 (ARM64)"
        case .validOtherGenshin(let pkg, let v):
            let verPart = v.map { " v\($0)" } ?? ""
            if let pkg, !pkg.isEmpty {
                return "非 B服包名 (\(pkg))\(verPart)"
            }
            return "原神 ARM64\(verPart)（非典型 B服包）"
        case .invalid(let r):
            return r
        }
    }

    var badgeColor: Color {
        switch self {
        case .none:              return .orange
        case .checking:          return .blue
        case .validBilibili:     return .green
        case .validOtherGenshin: return .orange
        case .invalid:           return .red
        }
    }

    var canLaunch: Bool {
        switch self {
        case .validBilibili, .validOtherGenshin: return true
        default: return false
        }
    }
}

enum APKScanOutcome {
    case found(String)
    case notFound
    case permissionDenied(String)
}

struct AndroidManifestInfo {
    let packageName: String?
    let versionName: String?
    let versionCode: Int?
}

/// Lightweight parser for Android binary XML (AXML) AndroidManifest.xml.
/// Extracts package name, versionName, and versionCode directly from <manifest>.
enum AndroidManifestParser {
    private static let typeStringPool: UInt16 = 0x0001
    private static let typeXml: UInt16 = 0x0003
    private static let typeXmlResourceMap: UInt16 = 0x0180
    private static let typeXmlStartElement: UInt16 = 0x0102
    private static let attrResIdVersionCode: UInt32 = 0x0101021b
    private static let attrResIdVersionName: UInt32 = 0x0101021c
    private static let dataTypeString: UInt8 = 0x03
    private static let dataTypeIntDec: UInt8 = 0x10
    private static let dataTypeIntHex: UInt8 = 0x11

    static func parse(_ data: Data) -> AndroidManifestInfo? {
        guard data.count >= 8 else { return nil }
        guard readUInt16(data, at: 0) == typeXml else { return nil }

        var strings: [String] = []
        var resIds: [UInt32] = []
        var pos = Int(readUInt16(data, at: 2))
        if pos < 8 { pos = 8 }

        while pos + 8 <= data.count {
            let chunkType = readUInt16(data, at: pos)
            let headerSize = Int(readUInt16(data, at: pos + 2))
            let chunkSize = Int(readUInt32(data, at: pos + 4))
            guard headerSize >= 8, chunkSize >= headerSize, pos + chunkSize <= data.count else { break }

            switch chunkType {
            case typeStringPool:
                strings = parseStringPool(data, chunkStart: pos, chunkSize: chunkSize)
            case typeXmlResourceMap:
                let count = (chunkSize - headerSize) / 4
                var ids: [UInt32] = []
                ids.reserveCapacity(count)
                for i in 0..<count {
                    ids.append(readUInt32(data, at: pos + headerSize + i * 4))
                }
                resIds = ids
            case typeXmlStartElement:
                // ResXMLTree_node header (16 bytes) + ResXMLTree_attrExt (20 bytes)
                if pos + headerSize + 20 <= pos + chunkSize {
                    let ext = pos + headerSize
                    let nameIdx = Int(readInt32(data, at: ext + 4))
                    let attrStart = Int(readUInt16(data, at: ext + 8))
                    let attrSize = Int(readUInt16(data, at: ext + 10))
                    let attrCount = Int(readUInt16(data, at: ext + 12))
                    let elemName = (nameIdx >= 0 && nameIdx < strings.count) ? strings[nameIdx] : ""
                    if elemName == "manifest", attrSize >= 20 {
                        var pkg: String?
                        var verName: String?
                        var verCode: Int?
                        let attrsBase = ext + attrStart
                        for i in 0..<attrCount {
                            let aOff = attrsBase + i * attrSize
                            guard aOff + 20 <= pos + chunkSize else { break }
                            let aNameIdx = Int(readInt32(data, at: aOff + 4))
                            let aRawIdx = Int(readInt32(data, at: aOff + 8))
                            let aType = data[aOff + 15]
                            let aData = readUInt32(data, at: aOff + 16)
                            let aName = (aNameIdx >= 0 && aNameIdx < strings.count) ? strings[aNameIdx] : ""
                            let aResId: UInt32 = (aNameIdx >= 0 && aNameIdx < resIds.count) ? resIds[aNameIdx] : 0

                            func resolvedString() -> String? {
                                if aType == dataTypeString {
                                    let idx = Int(aData)
                                    if idx >= 0 && idx < strings.count { return strings[idx] }
                                }
                                if aRawIdx >= 0 && aRawIdx < strings.count { return strings[aRawIdx] }
                                return nil
                            }

                            if aName == "package" {
                                pkg = resolvedString()
                            } else if aName == "versionName" || aResId == attrResIdVersionName {
                                verName = resolvedString()
                            } else if aName == "versionCode" || aResId == attrResIdVersionCode {
                                if aType == dataTypeIntDec || aType == dataTypeIntHex {
                                    verCode = Int(Int32(bitPattern: aData))
                                } else if let s = resolvedString(), let n = Int(s) {
                                    verCode = n
                                }
                            }
                        }
                        return AndroidManifestInfo(packageName: pkg, versionName: verName, versionCode: verCode)
                    }
                }
            default:
                break
            }
            pos += chunkSize
        }
        return nil
    }

    private static func parseStringPool(_ data: Data, chunkStart: Int, chunkSize: Int) -> [String] {
        guard chunkSize >= 28 else { return [] }
        let stringCount = Int(readUInt32(data, at: chunkStart + 8))
        let flags = readUInt32(data, at: chunkStart + 16)
        let stringsStart = Int(readUInt32(data, at: chunkStart + 20))
        let isUTF8 = (flags & (1 << 8)) != 0
        let offsetsStart = chunkStart + 28
        let chunkEnd = chunkStart + chunkSize
        guard stringCount >= 0, stringCount < 200_000, offsetsStart + stringCount * 4 <= chunkEnd else { return [] }

        var result: [String] = []
        result.reserveCapacity(stringCount)
        for i in 0..<stringCount {
            let relOff = Int(readUInt32(data, at: offsetsStart + i * 4))
            var p = chunkStart + stringsStart + relOff
            guard p >= chunkStart && p < chunkEnd else {
                result.append("")
                continue
            }
            if isUTF8 {
                // Skip UTF-16 char length (1 or 2 bytes)
                let b0 = data[p]; p += 1
                if (b0 & 0x80) != 0 { p += 1 }
                guard p < chunkEnd else { result.append(""); continue }
                // Read UTF-8 byte length (1 or 2 bytes)
                let b1 = data[p]; p += 1
                let byteLen: Int
                if (b1 & 0x80) != 0 {
                    guard p < chunkEnd else { result.append(""); continue }
                    byteLen = (Int(b1 & 0x7F) << 8) | Int(data[p]); p += 1
                } else {
                    byteLen = Int(b1)
                }
                guard p + byteLen <= chunkEnd else { result.append(""); continue }
                let str = String(data: data[p..<(p + byteLen)], encoding: .utf8) ?? ""
                result.append(str)
            } else {
                guard p + 2 <= chunkEnd else { result.append(""); continue }
                let u0 = Int(readUInt16(data, at: p)); p += 2
                let charLen: Int
                if (u0 & 0x8000) != 0 {
                    guard p + 2 <= chunkEnd else { result.append(""); continue }
                    let u1 = Int(readUInt16(data, at: p)); p += 2
                    charLen = ((u0 & 0x7FFF) << 16) | u1
                } else {
                    charLen = u0
                }
                let byteLen = charLen * 2
                guard p + byteLen <= chunkEnd else { result.append(""); continue }
                let str = String(data: data[p..<(p + byteLen)], encoding: .utf16LittleEndian) ?? ""
                result.append(str)
            }
        }
        return result
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readInt32(_ data: Data, at offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32(data, at: offset))
    }
}

// MARK: - Launcher ViewModel

final class GenshinLauncherState: ObservableObject {
    // Proven optimal Genshin Bilibili Server runtime parameters (locked for stability)
    static let genshinPackage = "com.miHoYo.ys.bilibili"
    static let genshinSkipLibs = "libgmesdk.so,libTencentGME.so,libmsaoaidsec.so,libmsaoaidauth.so"
    static let genshinGpuWhitelist = "Adreno (TM) 750"
    static let bilibiliDownloadURL = URL(string: "https://www.biligame.com/detail/?id=103496")!

    static var defaultDataDir: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("GenshinBiliMac/data", isDirectory: true).path
    }

    // Persisted user preferences
    @Published var apkPath: String {
        didSet {
            save()
            validateAPK()
        }
    }
    @Published var backend: RenderBackend { didSet { save() } }
    @Published var resolution: ResolutionOption { didSet { save() } }
    @Published var customWidth: Int { didSet { save() } }
    @Published var customHeight: Int { didSet { save() } }
    @Published var retina2x: Bool { didSet { save() } }
    @Published var launchFullscreen: Bool { didSet { save() } }
    @Published var uiDensity: Double { didSet { save() } }
    @Published var audioEnabled: Bool { didSet { save() } }
    @Published var camSensitivity: Double { didSet { save() } }
    @Published var dataDir: String {
        didSet {
            save()
            refreshDataDirSize()
        }
    }
    @Published var mvkVerbose: Bool { didSet { save() } }
    @Published var vkTrace: Bool { didSet { save() } }

    // Persisted fitted window sizes (key: "reqWxreqH", value: "fittedWxfittedH")
    // Prevents Dock auto-hide / multi-display visibleFrame jitter from triggering shader recompilation.
    @Published var lockedFittedSizes: [String: String] { didSet { save() } }

    // UI & process state
    @Published var selectedTab: GenshinTab = .home
    @Published var apkValidation: ApkValidation = .none
    @Published var isScanningAPK: Bool = false
    @Published var isDropTargeted: Bool = false
    @Published var isRunning: Bool = false
    @Published var launchedWidth: Int = 0
    @Published var launchedHeight: Int = 0
    @Published var lastExitStatus: Int32? = nil
    @Published var statusText: String = "准备就绪"
    @Published var elapsedSeconds: Int = 0
    @Published var logLines: [String] = []
    @Published var currentLogFilePath: String? = nil
    @Published var dataDirSizeText: String = "计算中..."
    @Published var editingDataDir: String = ""
    @Published var dataDirValidationError: String? = nil
    @Published var alertMessage: String? = nil
    @Published var pendingAngleConfirmation: Bool = false
    @Published var pendingAngleApplyPreset: Bool = false
    @Published var showDownloadsPermissionAlert: Bool = false
    @Published var downloadsPermissionMessage: String = ""

    let gpuName: String
    let memoryGB: Int

    private var process: Process?
    private var outputPipe: Pipe?
    private var timer: Timer?
    private var logFileHandle: FileHandle?
    private let logFileQueue = DispatchQueue(label: "io.github.genshinbili.mac.logfile", qos: .utility)
    private let defaults = UserDefaults.standard
    private let maxLogLines = 1500
    private let maxRetainedLogFiles = 20
    private var isLoading = true
    private var scanToken = 0
    private var dataSizeToken = 0
    private var userRequestedStop: Bool = false

    init() {
        self.gpuName = MTLCreateSystemDefaultDevice()?.name ?? "Apple Silicon GPU"
        self.memoryGB = Int(round(Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0))

        self.apkPath = defaults.string(forKey: "gb_apkPath") ?? ""
        // 旧版本的 "angle" 是「兼容模式」，v1.0.4 起该档位改为 Vulkan 兼容（关闭零拷贝）；
        // 旧的 ANGLE 选择迁移到新的兼容档位，实验性 ANGLE 需要显式选择 "angle-experimental"。
        let savedBackend = defaults.string(forKey: "gb_backend") ?? ""
        if savedBackend == "angle" {
            self.backend = .vulkanCompat
        } else {
            self.backend = RenderBackend(rawValue: savedBackend) ?? .vulkan
        }
        self.resolution = ResolutionOption(rawValue: defaults.string(forKey: "gb_resolution") ?? "") ?? .p720
        let cw = defaults.integer(forKey: "gb_customW")
        let ch = defaults.integer(forKey: "gb_customH")
        self.customWidth = cw >= 640 ? cw : 1280
        self.customHeight = ch >= 360 ? ch : 720
        self.retina2x = defaults.object(forKey: "gb_retina2x") != nil ? defaults.bool(forKey: "gb_retina2x") : false
        self.launchFullscreen = defaults.bool(forKey: "gb_fullscreen")
        let d = defaults.double(forKey: "gb_density")
        self.uiDensity = (d >= 1.5 && d <= 3.0) ? d : 2.0
        self.audioEnabled = defaults.object(forKey: "gb_audio") != nil ? defaults.bool(forKey: "gb_audio") : true
        let sens = defaults.double(forKey: "gb_camSens")
        self.camSensitivity = (sens >= 0.4 && sens <= 3.5) ? sens : 1.4
        let savedData = defaults.string(forKey: "gb_dataDir") ?? ""
        let initialDataDir = (!savedData.isEmpty && Self.validateDataDir(savedData) == nil)
            ? savedData
            : Self.defaultDataDir
        self.dataDir = initialDataDir
        self.editingDataDir = initialDataDir
        self.dataDirValidationError = Self.validateDataDir(initialDataDir)
        self.mvkVerbose = defaults.bool(forKey: "gb_mvkVerbose")
        self.vkTrace = defaults.bool(forKey: "gb_vkTrace")
        self.lockedFittedSizes = defaults.dictionary(forKey: "gb_lockedFittedSizes") as? [String: String] ?? [:]

        self.isLoading = false

        // Auto-discover Bilibili Genshin APK in ~/Downloads if none saved or saved path vanished.
        // Enumerating Downloads on the main thread can block launch for a long time (huge or
        // cloud/FUSE-backed folders, or a pending TCC prompt), so scan on a background queue.
        if apkPath.isEmpty || !FileManager.default.fileExists(atPath: apkPath) {
            let bookmark = defaults.data(forKey: "gb_scanFolderBookmark")
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard case .found(let found) = Self.scanDownloadsForGenshinAPK(extraBookmark: bookmark) else { return }
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.apkPath.isEmpty || !FileManager.default.fileExists(atPath: self.apkPath) {
                        self.apkPath = found
                    }
                }
            }
        }
        validateAPK()
        refreshDataDirSize()
    }

    private func save() {
        guard !isLoading else { return }
        defaults.set(apkPath, forKey: "gb_apkPath")
        defaults.set(backend.rawValue, forKey: "gb_backend")
        defaults.set(resolution.rawValue, forKey: "gb_resolution")
        defaults.set(customWidth, forKey: "gb_customW")
        defaults.set(customHeight, forKey: "gb_customH")
        defaults.set(retina2x, forKey: "gb_retina2x")
        defaults.set(launchFullscreen, forKey: "gb_fullscreen")
        defaults.set(uiDensity, forKey: "gb_density")
        defaults.set(audioEnabled, forKey: "gb_audio")
        defaults.set(camSensitivity, forKey: "gb_camSens")
        defaults.set(dataDir, forKey: "gb_dataDir")
        defaults.set(mvkVerbose, forKey: "gb_mvkVerbose")
        defaults.set(vkTrace, forKey: "gb_vkTrace")
        defaults.set(lockedFittedSizes, forKey: "gb_lockedFittedSizes")
    }

    // MARK: - Data Directory Safety Validation

    /// Validates that a data directory path is safe (not root, system directory, home directory,
    /// or top-level personal folder) so directory enumeration and cache cleanup cannot harm user files.
    static func validateDataDir(_ rawPath: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "数据目录路径不能为空。" }
        guard trimmed.hasPrefix("/") else { return "数据目录必须是绝对路径（以 / 开头）。" }

        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        let normalized = url.path
        let resolved = FileManager.default.fileExists(atPath: normalized)
            ? url.resolvingSymlinksInPath().path
            : normalized

        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let resolvedHome = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        let appBundlePath = Bundle.main.bundleURL.standardizedFileURL.path

        let forbiddenExact: Set<String> = [
            "/", "/System", "/Applications", "/Library", "/Users", "/Volumes",
            "/private", "/private/tmp", "/private/var", "/tmp", "/var",
            "/etc", "/private/etc", "/usr", "/opt", "/bin", "/sbin", "/dev",
            home, resolvedHome,
            "\(home)/Desktop", "\(home)/Documents", "\(home)/Downloads",
            "\(home)/Library", "\(home)/Library/Application Support",
            "\(home)/Pictures", "\(home)/Movies", "\(home)/Music",
            "\(home)/Public", "\(home)/Applications",
            "\(resolvedHome)/Desktop", "\(resolvedHome)/Documents", "\(resolvedHome)/Downloads",
            "\(resolvedHome)/Library", "\(resolvedHome)/Library/Application Support",
            "\(resolvedHome)/Pictures", "\(resolvedHome)/Movies", "\(resolvedHome)/Music",
            "\(resolvedHome)/Public", "\(resolvedHome)/Applications"
        ]

        let forbiddenPrefixes = [
            "/System/", "/etc/", "/private/etc/", "/usr/", "/bin/", "/sbin/", "/dev/",
            appBundlePath
        ]

        let forbiddenExactLower = Set(forbiddenExact.map { $0.lowercased() })
        let forbiddenPrefixesLower = forbiddenPrefixes.map { $0.lowercased() }

        for candidate in [normalized, resolved] {
            let lower = candidate.lowercased()
            if forbiddenExactLower.contains(lower) {
                return "出于安全保护，不能直接将根目录、系统目录或用户主/常用目录设为数据目录（建议在其中新建专用子目录，例如 .../GenshinData）。"
            }
            for prefix in forbiddenPrefixesLower {
                if lower == prefix || lower.hasPrefix(prefix.hasSuffix("/") ? prefix : prefix + "/") {
                    return "不能将系统目录或应用自身包内路径设为数据目录。"
                }
            }
        }
        return nil
    }

    @discardableResult
    func updateDataDir(_ rawPath: String) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if let err = Self.validateDataDir(trimmed) {
            dataDirValidationError = err
            return err
        }
        let normalized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        if dataDir != normalized {
            dataDir = normalized
        }
        editingDataDir = normalized
        dataDirValidationError = nil
        return nil
    }

    // MARK: - Window Resolution & Persistent Clamp

    struct ResolvedLaunchSize {
        let width: Int
        let height: Int
        let adjusted: Bool
        let reusedLocked: Bool
        let maxW: Int
        let maxH: Int
    }

    var effectiveWidth: Int { resolution.size?.0 ?? max(640, min(3840, customWidth)) }
    var effectiveHeight: Int { resolution.size?.1 ?? max(360, min(2160, customHeight)) }

    /// Largest window content size that fits on the current screen (menu bar, Dock and title bar excluded).
    static func maxFittingContentSize() -> (Int, Int) {
        guard let screen = NSScreen.main else { return (1920, 1080) }
        let visible = screen.visibleFrame
        let chrome = NSWindow.frameRect(
            forContentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled, .closable, .miniaturizable, .resizable]
        ).height - 200
        let maxW = max(640, Int(visible.width.rounded(.down)))
        let maxH = max(360, Int((visible.height - chrome).rounded(.down)))
        return (maxW, maxH)
    }

    /// Scale a requested window size down to fit the screen, preserving aspect ratio.
    /// A window larger than the screen is silently shrunk by macOS while the runtime keeps
    /// rendering at the requested size, which makes touch coordinates land in the wrong place.
    static func fitContentSize(_ width: Int, _ height: Int) -> (width: Int, height: Int, adjusted: Bool) {
        let (maxW, maxH) = maxFittingContentSize()
        guard width > maxW || height > maxH else { return (width, height, false) }
        let scale = min(Double(maxW) / Double(max(width, 1)), Double(maxH) / Double(max(height, 1)))
        var w = max(640, Int((Double(width) * scale).rounded(.down)))
        var h = max(360, Int((Double(height) * scale).rounded(.down)))
        // Round down to multiples of 8 so a 2px change in the Dock/menu-bar visible area cannot
        // produce a new window size (and a fresh shader/pipeline compile) on the next launch.
        w -= w % 8
        h -= h % 8
        if w < 640 { w = 640 }
        if h < 360 { h = 360 }
        return (w, h, true)
    }

    private static func parseSizeKey(_ value: String) -> (Int, Int)? {
        let parts = value.split(separator: "x")
        guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w >= 640, h >= 360 else { return nil }
        return (w, h)
    }

    /// Computes a stable launch window size. When clamping is needed, reuses a previously persisted
    /// clamped size if it still fits the current screen and stays close to the newly computed size,
    /// avoiding shader recompilation when Dock visibility or display layout shifts slightly.
    func resolveLaunchSize(persist: Bool = false) -> ResolvedLaunchSize {
        let reqW = effectiveWidth
        let reqH = effectiveHeight
        let (maxW, maxH) = Self.maxFittingContentSize()
        if reqW <= maxW && reqH <= maxH {
            return ResolvedLaunchSize(width: reqW, height: reqH, adjusted: false, reusedLocked: false, maxW: maxW, maxH: maxH)
        }

        let fresh = Self.fitContentSize(reqW, reqH)
        let key = "\(reqW)x\(reqH)"
        if let saved = lockedFittedSizes[key], let (cw, ch) = Self.parseSizeKey(saved) {
            let stillFits = cw <= maxW && ch <= maxH
            let closeToFresh = cw >= max(640, fresh.width - 160) && ch >= max(360, fresh.height - 96)
            if stillFits && closeToFresh {
                return ResolvedLaunchSize(width: cw, height: ch, adjusted: true, reusedLocked: true, maxW: maxW, maxH: maxH)
            }
        }

        if persist {
            lockedFittedSizes[key] = "\(fresh.width)x\(fresh.height)"
        }
        return ResolvedLaunchSize(width: fresh.width, height: fresh.height, adjusted: true, reusedLocked: false, maxW: maxW, maxH: maxH)
    }

    func resetLockedWindowSizes() {
        lockedFittedSizes.removeAll()
    }

    /// Effective Retina backing scale capped by physical screen dimensions (mirrors runtime launchIfReady).
    static func effectiveRetinaScale(windowWidth: Int, windowHeight: Int, retinaEnabled: Bool) -> Double {
        guard retinaEnabled else { return 1.0 }
        var backing = Double(NSScreen.main?.backingScaleFactor ?? 2.0)
        if backing > 1.0, windowWidth > 0, windowHeight > 0, let scr = NSScreen.main {
            let maxB = min(Double(scr.frame.size.width) / Double(windowWidth),
                           Double(scr.frame.size.height) / Double(windowHeight))
            if maxB > 0 && backing > maxB {
                backing = maxB
            }
        }
        return backing
    }

    var displayWidth: Int { isRunning && launchedWidth > 0 ? launchedWidth : resolveLaunchSize().width }
    var displayHeight: Int { isRunning && launchedHeight > 0 ? launchedHeight : resolveLaunchSize().height }

    var metalPixelSizeText: String {
        let sz = resolveLaunchSize()
        let scale = Self.effectiveRetinaScale(windowWidth: sz.width, windowHeight: sz.height, retinaEnabled: retina2x)
        let pw = Int(Double(sz.width) * scale)
        let ph = Int(Double(sz.height) * scale)
        if retina2x {
            return String(format: "%d × %d px (%.2gx)", pw, ph, scale)
        }
        return "\(pw) × \(ph) px"
    }

    var apkFileName: String {
        apkPath.isEmpty ? "未找到原神 B服 APK" : URL(fileURLWithPath: apkPath).lastPathComponent
    }

    var apkSizeText: String {
        guard !apkPath.isEmpty,
              let attrs = try? FileManager.default.attributesOfItem(atPath: apkPath),
              let sz = attrs[.size] as? Int64 else { return "" }
        return ByteCountFormatter.string(fromByteCount: sz, countStyle: .file)
    }

    // MARK: - Genshin APK Auto-Scan & Verification

    private static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoPermissionError { return true }
        if ns.domain == NSPOSIXErrorDomain && (ns.code == Int(EPERM) || ns.code == Int(EACCES)) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }

    static func scanDownloadsForGenshinAPK(extraBookmark: Data? = nil, extraDir: URL? = nil) -> APKScanOutcome {
        let fm = FileManager.default
        var searchDirs: [(URL, Bool)] = [] // (url, stopSecurityScopeAfter)

        if let extraDir {
            searchDirs.append((extraDir, false))
        }
        if let bookmark = extraBookmark {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                let started = resolved.startAccessingSecurityScopedResource()
                searchDirs.append((resolved, started))
            }
        }
        if let dl = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            searchDirs.append((dl, false))
        }
        if let dt = fm.urls(for: .desktopDirectory, in: .userDomainMask).first {
            searchDirs.append((dt, false))
        }

        defer {
            for (u, stop) in searchDirs where stop {
                u.stopAccessingSecurityScopedResource()
            }
        }

        var seenPaths = Set<String>()
        var candidates: [(URL, Date)] = []
        var deniedDirs: [String] = []
        // Bound the scan so a slow mount cannot keep a worker busy indefinitely.
        let deadline = Date().addingTimeInterval(3)
        for (dir, _) in searchDirs {
            let stdPath = dir.standardizedFileURL.path
            guard !seenPaths.contains(stdPath) else { continue }
            seenPaths.insert(stdPath)
            guard Date() < deadline else { break }
            do {
                let items = try fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                )
                for url in items where url.pathExtension.lowercased() == "apk" {
                    guard Date() < deadline else { break }
                    let name = url.lastPathComponent.lowercased()
                    let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                    let size = vals?.fileSize ?? 0
                    // Genshin APKs are > 150 MB and typically named ys_*.apk / yuanshen / genshin / bilibili
                    if size > 150_000_000 && (name.hasPrefix("ys_") || name.contains("yuanshen") || name.contains("genshin") || name.contains("bilibili")) {
                        candidates.append((url, vals?.contentModificationDate ?? .distantPast))
                    }
                }
            } catch {
                if isPermissionError(error) {
                    deniedDirs.append(dir.lastPathComponent)
                }
            }
        }
        candidates.sort { $0.1 > $1.1 }
        if let best = candidates.first?.0.path {
            return .found(best)
        }
        if !deniedDirs.isEmpty {
            return .permissionDenied("系统未授权访问「\(deniedDirs.joined(separator: "、"))」文件夹。")
        }
        return .notFound
    }

    func autoScanAPK(extraDir: URL? = nil) {
        guard !isScanningAPK else { return }
        isScanningAPK = true
        scanToken += 1
        let token = scanToken
        let bookmark = defaults.data(forKey: "gb_scanFolderBookmark")

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let outcome = Self.scanDownloadsForGenshinAPK(extraBookmark: bookmark, extraDir: extraDir)
            DispatchQueue.main.async {
                guard let self, self.scanToken == token else { return }
                self.isScanningAPK = false
                switch outcome {
                case .found(let found):
                    self.apkPath = found
                case .permissionDenied(let reason):
                    self.downloadsPermissionMessage = "\(reason)\n\n你可以前往「系统设置 → 隐私与安全性 → 文件与文件夹」开启权限，或直接点击下方「授权目录扫描」选择下载文件夹。"
                    self.showDownloadsPermissionAlert = true
                case .notFound:
                    self.alertMessage = "未在「下载」或「桌面」目录自动发现原神 B服安装包（ys_*.apk）。\n\n请手动点击「选择 APK」指定文件，或点击「下载官方 B服 APK」前往 B站游戏中心获取。"
                }
            }
        }

        // The directory call itself can block behind a pending TCC prompt; never leave the UI stuck.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.scanToken == token, self.isScanningAPK else { return }
            self.isScanningAPK = false
            self.downloadsPermissionMessage = "扫描超时：下载目录响应缓慢，或正在等待 macOS「文件和文件夹」授权。\n\n你可以前往系统设置授权「下载文件夹」，或手动授权目录 / 直接选择 APK 文件。"
            self.showDownloadsPermissionAlert = true
        }
    }

    func openFilesAndFoldersPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    func pickScanFolderAndRescan() {
        let panel = NSOpenPanel()
        panel.title = "选择包含原神 APK 的文件夹（如「下载」）"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if let dl = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            panel.directoryURL = dl
        }
        if panel.runModal() == .OK, let url = panel.url {
            if let bm = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(bm, forKey: "gb_scanFolderBookmark")
            }
            autoScanAPK(extraDir: url)
        }
    }

    private static func readManifestFromAPK(at path: String) -> AndroidManifestInfo? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", path, "AndroidManifest.xml"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0, !data.isEmpty else { return nil }
            return AndroidManifestParser.parse(data)
        } catch {
            return nil
        }
    }

    func validateAPK() {
        let path = apkPath
        guard !path.isEmpty else {
            apkValidation = .none
            return
        }
        guard FileManager.default.fileExists(atPath: path) else {
            apkValidation = .invalid(reason: "文件不存在，请重新选择")
            return
        }

        apkValidation = .checking
        DispatchQueue.global(qos: .userInitiated).async {
            // 1. Fast central-directory listing via /usr/bin/zipinfo -1 (takes < 50 ms even on 500 MB APK)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
            p.arguments = ["-1", path]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = Pipe()
            var output = ""
            var zipStatus: Int32 = -1
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                zipStatus = p.terminationStatus
                output = String(data: data, encoding: .utf8) ?? ""
            } catch {
                DispatchQueue.main.async {
                    if self.apkPath == path {
                        self.apkValidation = .invalid(reason: "无法读取 APK 压缩结构")
                    }
                }
                return
            }

            // 2. Parse binary AndroidManifest.xml for real package name & version metadata
            let manifest = (zipStatus == 0 && output.contains("AndroidManifest.xml"))
                ? Self.readManifestFromAPK(at: path)
                : nil

            let hasArm64Yuanshen = output.contains("lib/arm64-v8a/libyuanshen.so")
            let hasBiliSDK = output.contains("assets/bili") || output.contains("bilibili") || output.contains("gsc_")
                || URL(fileURLWithPath: path).lastPathComponent.lowercased().contains("ys_")

            // Prefer manifest versionName (trim build suffix like 7.2.0_48751704 -> 7.2.0), fall back to filename
            var version: String? = nil
            if let vName = manifest?.versionName, !vName.isEmpty {
                if let range = vName.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) {
                    version = String(vName[range])
                } else {
                    version = vName
                }
            } else {
                let fname = URL(fileURLWithPath: path).lastPathComponent
                if let range = fname.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) {
                    version = String(fname[range])
                }
            }

            let result: ApkValidation
            if zipStatus != 0 || output.isEmpty {
                result = .invalid(reason: "无法读取 APK 压缩结构（文件可能已损坏或不是 APK）")
            } else if !hasArm64Yuanshen {
                if let pkg = manifest?.packageName, !pkg.isEmpty {
                    result = .invalid(reason: "非原神 ARM64 安装包（包名：\(pkg)）")
                } else {
                    result = .invalid(reason: "非原神 ARM64 安装包（缺少 libyuanshen.so）")
                }
            } else if let pkg = manifest?.packageName, !pkg.isEmpty {
                if pkg == Self.genshinPackage {
                    result = .validBilibili(version: version, versionCode: manifest?.versionCode)
                } else {
                    result = .validOtherGenshin(packageName: pkg, version: version)
                }
            } else if hasBiliSDK {
                result = .validBilibili(version: version, versionCode: manifest?.versionCode)
            } else {
                result = .validOtherGenshin(packageName: nil, version: version)
            }

            DispatchQueue.main.async {
                if self.apkPath == path {
                    self.apkValidation = result
                }
            }
        }
    }

    // MARK: - Quality Presets & Backend Switching

    func requestBackendChange(_ target: RenderBackend, applyPresetResolution: Bool = false) {
        if target == .angleExperimental && backend != .angleExperimental {
            pendingAngleApplyPreset = applyPresetResolution
            pendingAngleConfirmation = true
            return
        }
        backend = target
        if applyPresetResolution && target == .angleExperimental {
            resolution = .p720
            retina2x = false
        }
    }

    func confirmAngleExperimental() {
        backend = .angleExperimental
        if pendingAngleApplyPreset {
            resolution = .p720
            retina2x = false
        }
        pendingAngleApplyPreset = false
        pendingAngleConfirmation = false
    }

    func applyPreset(_ id: String) {
        switch id {
        case "smooth":
            backend = .vulkan; resolution = .p720; retina2x = false
        case "balanced":
            backend = .vulkan; resolution = .p900; retina2x = false
        case "fhd":
            backend = .vulkan; resolution = .p1080; retina2x = false
        case "retina2k":
            backend = .vulkan; resolution = .p720; retina2x = true
        case "compat":
            backend = .vulkanCompat; resolution = .p720; retina2x = false
        case "angleExperimental":
            requestBackendChange(.angleExperimental, applyPresetResolution: true)
        default:
            break
        }
    }

    // MARK: - Bundle Runtime Paths

    struct RuntimePaths {
        let runtimeBinary: String
        let artDir: String
        let frameworkDex: String
        let frameworkRes: String
        let androidSystem: String
        let cacertsDir: String
        let angleEgl: String
        let angleGles: String
        let moltenVk: String?
    }

    func resolveRuntimePaths() -> Result<RuntimePaths, NSError> {
        let fm = FileManager.default
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        let macOS = contents.appendingPathComponent("MacOS")
        let fw = contents.appendingPathComponent("Frameworks")
        let res = contents.appendingPathComponent("Resources")

        let bin = macOS.appendingPathComponent("genshin-runtime").path
        let art = res.appendingPathComponent("java-runtime/com.android.art").path
        let dex = res.appendingPathComponent("husk-framework.dex").path
        let fres = res.appendingPathComponent("java-runtime/framework-res.apk").path
        let sys = res.appendingPathComponent("android-system").path
        let ca = res.appendingPathComponent("android-system/cacerts").path
        let egl = fw.appendingPathComponent("libEGL.dylib").path
        let gles = fw.appendingPathComponent("libGLESv2.dylib").path
        let mvk = fw.appendingPathComponent("libMoltenVK.dylib").path

        let checks: [(String, String)] = [
            ("原神运行时 (genshin-runtime)", bin),
            ("Android ART 运行时", art),
            ("Husk 框架 (husk-framework.dex)", dex),
            ("系统字体与根证书", sys),
            ("ANGLE libEGL.dylib", egl),
            ("ANGLE libGLESv2.dylib", gles),
        ]
        for (label, p) in checks where !fm.fileExists(atPath: p) {
            return .failure(NSError(domain: "GenshinBiliMac", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "应用包不完整，缺少 \(label)\n路径：\(p)"
            ]))
        }
        return .success(RuntimePaths(
            runtimeBinary: bin, artDir: art, frameworkDex: dex, frameworkRes: fres,
            androidSystem: sys, cacertsDir: ca, angleEgl: egl, angleGles: gles,
            moltenVk: fm.fileExists(atPath: mvk) ? mvk : nil
        ))
    }

    // MARK: - Persistent Log File Helpers

    private static let allowedInheritedEnvKeys: [String] = [
        "PATH", "HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE",
        "TMPDIR", "SHELL", "__CF_USER_TEXT_ENCODING", "XPC_FLAGS", "XPC_SERVICE_NAME"
    ]

    var logsDirPath: String {
        URL(fileURLWithPath: dataDir).appendingPathComponent("logs", isDirectory: true).path
    }

    private func openNewRuntimeLogFile(headerLines: [String]) -> String? {
        let fm = FileManager.default
        let dirURL = URL(fileURLWithPath: logsDirPath, isDirectory: true)
        do {
            try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        // Rotate old runtime logs to keep disk usage bounded
        if let files = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let runtimeLogs = files
                .filter { $0.lastPathComponent.hasPrefix("runtime-") && $0.pathExtension == "log" }
                .sorted { lhs, rhs in
                    let d1 = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let d2 = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return d1 > d2
                }
            if runtimeLogs.count >= maxRetainedLogFiles {
                for old in runtimeLogs.dropFirst(maxRetainedLogFiles - 1) {
                    try? fm.removeItem(at: old)
                }
            }
        }

        let fileURL = dirURL.appendingPathComponent("runtime-\(Self.fileTimestampNow()).log")
        fm.createFile(atPath: fileURL.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: fileURL) else { return nil }

        let initialData = (headerLines.joined(separator: "\n") + "\n").data(using: .utf8)
        logFileQueue.async { [weak self] in
            guard let self else {
                try? fh.close()
                return
            }
            if let prev = self.logFileHandle {
                try? prev.synchronize()
                try? prev.close()
            }
            self.logFileHandle = fh
            if let initialData {
                try? fh.write(contentsOf: initialData)
            }
        }
        return fileURL.path
    }

    private func writeRawLogToFile(_ data: Data) {
        guard !data.isEmpty else { return }
        logFileQueue.async { [weak self] in
            guard let fh = self?.logFileHandle else { return }
            try? fh.write(contentsOf: data)
        }
    }

    private func writeLinesToLogFile(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        let text = lines.joined(separator: "\n") + "\n"
        guard let data = text.data(using: .utf8) else { return }
        logFileQueue.async { [weak self] in
            guard let fh = self?.logFileHandle else { return }
            try? fh.write(contentsOf: data)
        }
    }

    private func closeRuntimeLogFile(
        drainHandle: FileHandle? = nil,
        footerLines: [String] = [],
        saveCrashCopy: Bool,
        exitStatus: Int32,
        terminationReason: Process.TerminationReason,
        completion: (([String]) -> Void)? = nil
    ) {
        let logPath = self.currentLogFilePath
        let logsDir = self.logsDirPath

        logFileQueue.async { [weak self] in
            var tailLines: [String] = []
            if let drainHandle {
                let tailData = drainHandle.readDataToEndOfFile()
                if !tailData.isEmpty {
                    if let fh = self?.logFileHandle {
                        try? fh.write(contentsOf: tailData)
                    }
                    let tailText = String(decoding: tailData, as: UTF8.self)
                    tailLines = tailText.components(separatedBy: .newlines)
                }
            }
            if !footerLines.isEmpty,
               let footerData = (footerLines.joined(separator: "\n") + "\n").data(using: .utf8),
               let fh = self?.logFileHandle {
                try? fh.write(contentsOf: footerData)
            }
            if let fh = self?.logFileHandle {
                try? fh.synchronize()
                try? fh.close()
                self?.logFileHandle = nil
            }
            if let completion {
                DispatchQueue.main.async {
                    completion(tailLines)
                }
            }
            guard saveCrashCopy, let logPath else { return }
            let crashURL = URL(fileURLWithPath: logsDir, isDirectory: true)
                .appendingPathComponent("crash-\(Self.fileTimestampNow()).log")
            let reasonStr = (terminationReason == .uncaughtSignal) ? "signal" : "exit"
            let header = "=== 原神 B服 异常退出日志 (\(Self.timestampNow())) ===\n退出原因: \(reasonStr) (code=\(exitStatus))\n完整运行日志来源: \(logPath)\n\n"
            if let body = try? String(contentsOfFile: logPath, encoding: .utf8) {
                try? (header + body).write(to: crashURL, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - Launch / Stop

    func launch() {
        guard !isRunning else { return }
        guard apkValidation.canLaunch else {
            alertMessage = "请先选择有效的《原神》B服 Android ARM64 安装包（.apk）。"
            return
        }
        if let err = Self.validateDataDir(dataDir) {
            alertMessage = "数据目录无效：\(err)"
            return
        }

        let paths: RuntimePaths
        switch resolveRuntimePaths() {
        case .success(let p): paths = p
        case .failure(let e): alertMessage = e.localizedDescription; return
        }

        do {
            try FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        } catch {
            alertMessage = "无法创建数据目录 \(dataDir)：\(error.localizedDescription)"
            return
        }

        let resolved = resolveLaunchSize(persist: true)
        let launchW = resolved.width
        let launchH = resolved.height
        let pixelScale = Self.effectiveRetinaScale(windowWidth: launchW, windowHeight: launchH, retinaEnabled: retina2x)
        let pixelSizeText = retina2x
            ? String(format: "%d × %d px (%.2gx)", Int(Double(launchW) * pixelScale), Int(Double(launchH) * pixelScale), pixelScale)
            : "\(launchW) × \(launchH) px"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: paths.runtimeBinary)
        proc.arguments = [apkPath, "\(launchW)", "\(launchH)", String(format: "%.2f", uiDensity)]

        // Whitelist inherited environment variables to avoid leaking host secrets/tokens to the runtime
        let parentEnv = ProcessInfo.processInfo.environment
        var env: [String: String] = [:]
        for key in Self.allowedInheritedEnvKeys {
            if let value = parentEnv[key] {
                env[key] = value
            }
        }
        if env["PATH"] == nil {
            env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        }

        env["TL_ART"] = paths.artDir
        env["TL_FRAMEWORK"] = paths.frameworkDex
        env["TL_FRAMEWORK_RES"] = paths.frameworkRes
        env["TL_SYSFONTS"] = paths.androidSystem
        env["TL_CACERTS"] = paths.cacertsDir
        env["TL_DATA"] = dataDir
        env["TL_ANGLE_EGL"] = paths.angleEgl
        env["TL_ANGLE_GLES"] = paths.angleGles
        env["TL_GLES_CLAIM"] = "0"
        env["TL_PACKAGE"] = Self.genshinPackage
        env["TL_SKIP"] = Self.genshinSkipLibs
        env["TL_GL_RENDERER"] = Self.genshinGpuWhitelist
        env["TL_TITLE"] = "原神 B服"
        env["TL_RETINA"] = retina2x ? "1" : "0"
        env["TL_CAM_SENS"] = String(format: "%.2f", camSensitivity)

        if backend == .angleExperimental {
            env["TL_VK"] = "0"
        } else if let mvk = paths.moltenVk {
            env["TL_VK"] = mvk
            if backend == .vulkanCompat { env["TL_NO_ZEROCOPY"] = "1" }
        } else {
            env["TL_VK"] = "0"
        }

        if !audioEnabled { env["TL_AUDIO_MUTE"] = "1" }
        if launchFullscreen { env["TL_FULLSCREEN"] = "1" }
        if mvkVerbose { env["MVK_CONFIG_LOG_LEVEL"] = "2" }
        if vkTrace { env["TL_VK_TRACE"] = "1" }

        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        self.outputPipe = pipe

        var headerLines = [
            "=== 原神 B服 启动日志 (\(Self.timestampNow())) ===",
            "安装包: \(apkFileName) (\(apkSizeText)) [\(apkValidation.badgeText)]",
            "图形: \(backend.shortName) | 窗口: \(launchW)×\(launchH) | Retina: \(retina2x ? "开启" : "1x") (\(pixelSizeText))",
            "数据目录: \(dataDir)",
            "音频: \(audioEnabled ? "开启 (AudioToolbox 48kHz)" : "静音") | 视角灵敏度: \(String(format: "%.1fx", camSensitivity))"
        ]
        if resolved.adjusted {
            if resolved.reusedLocked {
                headerLines.insert("注意: 沿用已锁定的稳定窗口尺寸 \(launchW)×\(launchH)（请求 \(effectiveWidth)×\(effectiveHeight)，避免屏幕微调触发着色器重编译）。", at: 2)
            } else {
                headerLines.insert("注意: 当前屏幕可用区域无法容纳 \(effectiveWidth)×\(effectiveHeight)，已自动等比调整并锁定为 \(launchW)×\(launchH)。", at: 2)
            }
        }
        let logFile = openNewRuntimeLogFile(headerLines: headerLines + [""])
        currentLogFilePath = logFile
        if let logFile {
            headerLines.append("日志文件: \(logFile)")
        }
        headerLines.append("")

        logLines = headerLines
        launchedWidth = launchW
        launchedHeight = launchH
        lastExitStatus = nil
        elapsedSeconds = 0
        userRequestedStop = false

        let fh = pipe.fileHandleForReading
        fh.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.writeRawLogToFile(data)
            let text = String(decoding: data, as: UTF8.self)
            let parts = text.components(separatedBy: .newlines)
            DispatchQueue.main.async { self?.appendLogs(parts) }
        }

        proc.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self else { return }
                let readHandle = self.outputPipe?.fileHandleForReading
                readHandle?.readabilityHandler = nil
                self.outputPipe = nil
                self.isRunning = false
                self.timer?.invalidate()
                self.timer = nil
                self.lastExitStatus = p.terminationStatus
                let wasUserStop = self.userRequestedStop
                self.userRequestedStop = false
                let normalExit = wasUserStop || p.terminationStatus == 0 || (p.terminationReason == .uncaughtSignal && p.terminationStatus == SIGTERM)
                if normalExit {
                    self.statusText = "原神已正常退出"
                } else {
                    self.statusText = "进程异常退出（退出码 \(p.terminationStatus)），已保存崩溃日志"
                }
                let footer = ["", "=== 进程结束 (status=\(p.terminationStatus), reason=\(p.terminationReason == .uncaughtSignal ? "signal" : "exit")) ==="]
                self.process = nil
                self.closeRuntimeLogFile(
                    drainHandle: readHandle,
                    footerLines: footer,
                    saveCrashCopy: !normalExit,
                    exitStatus: p.terminationStatus,
                    terminationReason: p.terminationReason
                ) { [weak self] tailLines in
                    guard let self else { return }
                    if !tailLines.isEmpty { self.appendLogs(tailLines) }
                    self.appendLogs(footer)
                    self.refreshDataDirSize()
                }
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.isRunning = true
            self.statusText = "原神运行中（PID \(proc.processIdentifier)）"
            self.timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.elapsedSeconds += 1
            }
        } catch {
            fh.readabilityHandler = nil
            self.outputPipe = nil
            closeRuntimeLogFile(saveCrashCopy: false, exitStatus: -1, terminationReason: .exit)
            alertMessage = "启动失败：\(error.localizedDescription)"
        }
    }

    func stop() {
        guard let proc = process, proc.isRunning else { return }
        userRequestedStop = true
        statusText = "正在退出原神..."
        proc.terminate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak proc] in
            if let p = proc, p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }

    func appendLogs(_ lines: [String]) {
        let nonEmpty = lines.filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return }
        logLines.append(contentsOf: nonEmpty)
        if logLines.count > maxLogLines {
            logLines.removeFirst(logLines.count - maxLogLines)
        }
    }

    func clearLogs() { logLines.removeAll() }

    func copyLogs() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logLines.joined(separator: "\n"), forType: .string)
    }

    func exportLogs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "genshin-bili-mac-log-\(Int(Date().timeIntervalSince1970)).txt"
        panel.allowedContentTypes = [.plainText]
        if panel.runModal() == .OK, let url = panel.url {
            // Prefer the full persisted log file when available so early startup lines are preserved
            if let path = currentLogFilePath,
               let fullContent = try? String(contentsOfFile: path, encoding: .utf8),
               !fullContent.isEmpty {
                try? fullContent.write(to: url, atomically: true, encoding: .utf8)
            } else {
                try? logLines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    func openLogsDir() {
        guard Self.validateDataDir(dataDir) == nil else {
            alertMessage = "请先配置有效的数据目录。"
            return
        }
        try? FileManager.default.createDirectory(atPath: logsDirPath, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: logsDirPath))
    }

    // MARK: - Pickers & Storage Tools

    func pickAPK() {
        let panel = NSOpenPanel()
        panel.title = "选择《原神》B服 Android ARM64 安装包 (.apk)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let apkType = UTType(filenameExtension: "apk") { panel.allowedContentTypes = [apkType] }
        if panel.runModal() == .OK, let url = panel.url { apkPath = url.path }
    }

    func pickDataDir() {
        let panel = NSOpenPanel()
        panel.title = "选择原神资源存储目录（可直接指向已有数据目录免重复下载）"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if FileManager.default.fileExists(atPath: dataDir) {
            panel.directoryURL = URL(fileURLWithPath: dataDir)
        }
        if panel.runModal() == .OK, let url = panel.url {
            if let err = updateDataDir(url.path) {
                alertMessage = err
            }
        }
    }

    func openDataDir() {
        if let err = Self.validateDataDir(dataDir) {
            alertMessage = err
            return
        }
        try? FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: dataDir))
    }

    func openBilibiliDownloadPage() {
        NSWorkspace.shared.open(Self.bilibiliDownloadURL)
    }

    func clearTempCache() {
        guard !isRunning else {
            alertMessage = "请先停止游戏后再清理缓存。"
            return
        }
        if let err = Self.validateDataDir(dataDir) {
            alertMessage = "拒绝清理缓存：\(err)"
            return
        }
        let fm = FileManager.default
        let resolvedBase = URL(fileURLWithPath: dataDir).resolvingSymlinksInPath().path
        let basePrefix = resolvedBase.hasSuffix("/") ? resolvedBase : resolvedBase + "/"
        let cacheDirs = [
            URL(fileURLWithPath: dataDir).appendingPathComponent("cache"),
            URL(fileURLWithPath: dataDir).appendingPathComponent("code_cache"),
            URL(fileURLWithPath: dataDir).appendingPathComponent("sdcard/Android/data/\(Self.genshinPackage)/cache")
        ]
        var cleared = 0
        for dir in cacheDirs where fm.fileExists(atPath: dir.path) {
            let resolvedTarget = dir.resolvingSymlinksInPath().path
            // Ensure symlink traversal cannot escape the validated data directory
            guard resolvedTarget.hasPrefix(basePrefix) else { continue }
            if (try? fm.removeItem(at: dir)) != nil { cleared += 1 }
        }
        refreshDataDirSize()
        alertMessage = cleared > 0 ? "已清理 \(cleared) 个临时缓存目录（已下载的游戏资源包与登录态已保留）。" : "当前没有可清理的临时缓存。"
    }

    func refreshDataDirSize() {
        let path = dataDir
        dataSizeToken += 1
        let token = dataSizeToken

        if let err = Self.validateDataDir(path) {
            dataDirSizeText = "路径无效（\(err)）"
            return
        }
        dataDirSizeText = "计算中..."
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fm = FileManager.default
            guard fm.fileExists(atPath: path) else {
                DispatchQueue.main.async {
                    guard let self, self.dataSizeToken == token else { return }
                    self.dataDirSizeText = "尚未下载（首次启动自动创建）"
                }
                return
            }
            var total: Int64 = 0
            var timedOut = false
            let deadline = Date().addingTimeInterval(8)
            if let e = fm.enumerator(
                at: URL(fileURLWithPath: path),
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let url as URL in e {
                    if Date() > deadline {
                        timedOut = true
                        break
                    }
                    if let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                       v.isRegularFile == true, let sz = v.fileSize {
                        total += Int64(sz)
                    }
                }
            }
            let baseText = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            let text = timedOut ? "≥ \(baseText)（目录较大）" : baseText
            DispatchQueue.main.async {
                guard let self, self.dataSizeToken == token else { return }
                self.dataDirSizeText = text
            }
        }
    }

    static func timestampNow() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: Date())
    }

    static func fileTimestampNow() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    var formattedElapsed: String {
        String(format: "%02d:%02d", elapsedSeconds / 60, elapsedSeconds % 60)
    }
}

// MARK: - Main View

struct MainLauncherView: View {
    @ObservedObject var state: GenshinLauncherState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                Group {
                    switch state.selectedTab {
                    case .home:        HomeTabView(state: state)
                    case .settings:    SettingsTabView(state: state)
                    case .diagnostics: DiagnosticsTabView(state: state)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            bottomBar
        }
        .frame(minWidth: 820, minHeight: 580)
        .alert("提示", isPresented: Binding(
            get: { state.alertMessage != nil },
            set: { if !$0 { state.alertMessage = nil } }
        )) {
            Button("确定", role: .cancel) { state.alertMessage = nil }
        } message: {
            Text(state.alertMessage ?? "")
        }
        .alert("启用 ANGLE 实验性渲染？", isPresented: $state.pendingAngleConfirmation) {
            Button("取消", role: .cancel) {
                state.pendingAngleApplyPreset = false
                state.pendingAngleConfirmation = false
            }
            Button("仍然启用") {
                state.confirmAngleExperimental()
            }
        } message: {
            Text("ANGLE (OpenGL ES 3.0 → Metal) 为实验性路径，首次启动编译着色器通常需要数分钟，加载速度明显慢于 Vulkan。\n\n如仅需解决画面或零拷贝兼容问题，推荐优先使用「Vulkan 兼容」模式。确定切换到 ANGLE 实验性吗？")
        }
        .alert("需要文件夹访问权限", isPresented: $state.showDownloadsPermissionAlert) {
            Button("前往系统设置授权") {
                state.openFilesAndFoldersPrivacySettings()
            }
            Button("手动授权扫描目录...") {
                state.pickScanFolderAndRescan()
            }
            Button("直接选择 APK...") {
                state.pickAPK()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(state.downloadsPermissionMessage)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Genshin Bilibili Edition Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.12, green: 0.36, blue: 0.78), Color(red: 0.25, green: 0.56, blue: 0.94)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .frame(width: 38, height: 38)
                    Image(systemName: "sparkle")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(Color(red: 1.0, green: 0.94, blue: 0.75))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("原神 B服")
                        .font(.system(size: 16, weight: .bold))
                    Text("macOS Apple Silicon 专版")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 14)

            ForEach(GenshinTab.allCases) { tab in
                Button {
                    state.selectedTab = tab
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 14))
                            .frame(width: 20)
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: state.selectedTab == tab ? .semibold : .regular))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(state.selectedTab == tab ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
                    .foregroundColor(state.selectedTab == tab ? .accentColor : .primary)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 4) {
                Label(state.gpuName, systemImage: "cpu")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Label("\(state.memoryGB) GB 统一内存 · ARM64", systemImage: "memorychip")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Text("零虚拟机 · Metal 直连")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary.opacity(0.85))
                    .padding(.top, 2)
            }
            .padding(14)
        }
        .frame(width: 205)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(state.isRunning ? Color.green : (state.lastExitStatus != nil && state.lastExitStatus != 0 ? Color.orange : Color.secondary.opacity(0.5)))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                Text(state.statusText)
                    .font(.system(size: 12, weight: .medium))
                Text("\(state.backend.shortName) · \(state.displayWidth)×\(state.displayHeight)\(state.retina2x ? " (视网膜)" : " (1x)") · \(state.audioEnabled ? "音频开启" : "已静音")")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Spacer()

            if state.isRunning {
                Text(state.formattedElapsed)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.secondary)

                Button("查看日志") { state.selectedTab = .diagnostics }

                Button(role: .destructive) {
                    state.stop()
                } label: {
                    Label("退出游戏", systemImage: "stop.fill")
                        .frame(minWidth: 96)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
            } else {
                if state.lastExitStatus != nil && state.lastExitStatus != 0 {
                    Button {
                        state.selectedTab = .diagnostics
                    } label: {
                        Label("查看错误日志", systemImage: "exclamationmark.triangle")
                    }
                }
                Button {
                    state.launch()
                } label: {
                    Label("启动原神", systemImage: "play.fill")
                        .frame(minWidth: 112)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!state.apkValidation.canLaunch)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color(NSColor.controlBackgroundColor))
    }
}

// MARK: - Tab 1: Home

struct HomeTabView: View {
    @ObservedObject var state: GenshinLauncherState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Hero Card
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(
                            colors: [
                                Color(red: 0.11, green: 0.24, blue: 0.52),
                                Color(red: 0.18, green: 0.38, blue: 0.72),
                                Color(red: 0.27, green: 0.28, blue: 0.62)
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("《原神》哔哩哔哩服 · Mac 原生运行版")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundColor(.white)
                            Spacer()
                            Text("Vulkan 1.2 + Metal")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.18))
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        }
                        Text("专为 M 系列芯片打造：ARM64 指令原生直译、MoltenVK 延迟渲染、48kHz 原生音频、键鼠与手柄即插即用。")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.86))
                    }
                    .padding(16)
                }

                // Bilibili APK Card
                GroupBox {
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            Label("B服安装包 (com.miHoYo.ys.bilibili)", systemImage: "shippingbox.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Text(state.apkValidation.badgeText)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(state.apkValidation.badgeColor.opacity(0.15))
                                .foregroundColor(state.apkValidation.badgeColor)
                                .clipShape(Capsule())
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(state.apkFileName)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                if !state.apkSizeText.isEmpty {
                                    Text(state.apkSizeText)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                            }
                            Text(state.apkPath.isEmpty ? "拖入《原神》B服官方 ARM64 安装包 (.apk)，或点击下方按钮自动扫描 / 选择" : state.apkPath)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(state.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                                              style: StrokeStyle(lineWidth: state.isDropTargeted ? 2 : 1, dash: [5]))
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(state.isDropTargeted ? Color.accentColor.opacity(0.08) : Color(NSColor.textBackgroundColor).opacity(0.5))
                                )
                        )
                        .onDrop(of: [.fileURL], isTargeted: $state.isDropTargeted) { providers in
                            guard let provider = providers.first else { return false }
                            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                                if let url = url, url.pathExtension.lowercased() == "apk" {
                                    DispatchQueue.main.async { state.apkPath = url.path }
                                }
                            }
                            return true
                        }

                        HStack(spacing: 8) {
                            Button { state.pickAPK() } label: { Label("选择 APK...", systemImage: "folder") }
                            Button { state.autoScanAPK() } label: {
                                Label(state.isScanningAPK ? "扫描中…" : "自动扫描下载目录",
                                      systemImage: state.isScanningAPK ? "hourglass" : "magnifyingglass")
                            }
                            .disabled(state.isScanningAPK)
                            Spacer()
                            Button { state.openBilibiliDownloadPage() } label: {
                                Label("下载官方 B服 APK", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 12))
                        }
                    }
                    .padding(6)
                }

                // Quality Preset Grid
                GroupBox {
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            Label("画质档位", systemImage: "sparkles.tv")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Text("渲染分辨率：\(state.metalPixelSizeText)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                        }

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                            QualityTile(
                                title: "流畅省电",
                                detail: "720p · 1x · Vulkan",
                                active: state.backend == .vulkan && state.resolution == .p720 && !state.retina2x
                            ) { state.applyPreset("smooth") }

                            QualityTile(
                                title: "高清均衡（推荐）",
                                detail: "900p · 1x · Vulkan",
                                active: state.backend == .vulkan && state.resolution == .p900 && !state.retina2x
                            ) { state.applyPreset("balanced") }

                            QualityTile(
                                title: "1080P 全高清",
                                detail: "1080p · 1x · Vulkan",
                                active: state.backend == .vulkan && state.resolution == .p1080 && !state.retina2x
                            ) { state.applyPreset("fhd") }

                            QualityTile(
                                title: "视网膜高清",
                                detail: "720p × 视网膜（按屏幕上限）",
                                active: state.backend == .vulkan && state.resolution == .p720 && state.retina2x
                            ) { state.applyPreset("retina2k") }

                            QualityTile(
                                title: "兼容模式",
                                detail: "720p · Vulkan 兼容（无零拷贝）",
                                active: state.backend == .vulkanCompat
                            ) { state.applyPreset("compat") }

                            QualityTile(
                                title: "ANGLE 实验性",
                                detail: "720p · 首次编译慢",
                                active: state.backend == .angleExperimental
                            ) { state.applyPreset("angleExperimental") }
                        }

                        Divider()

                        HStack(spacing: 18) {
                            Toggle("开启声音", isOn: $state.audioEnabled)
                            Toggle("启动后全屏 (⌘F)", isOn: $state.launchFullscreen)
                            Spacer()
                            Button("更多画质与键位 →") { state.selectedTab = .settings }
                                .buttonStyle(.link)
                                .font(.system(size: 12))
                        }
                        .font(.system(size: 12.5))
                    }
                    .padding(6)
                }

                // Data Dir Strip
                GroupBox {
                    HStack(spacing: 10) {
                        Image(systemName: "internaldrive.fill")
                            .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("原神资源目录")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("(\(state.dataDirSizeText))")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            Text(state.dataDir)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button("更改目录...") { state.pickDataDir() }
                        Button("打开") { state.openDataDir() }
                    }
                    .padding(4)
                }
            }
            .padding(20)
        }
    }
}

struct QualityTile: View {
    let title: String
    let detail: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    if active {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.accentColor)
                            .font(.system(size: 12.5))
                    }
                }
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? Color.accentColor.opacity(0.13) : Color(NSColor.controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(active ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: active ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 2: Graphics & Controls

struct SettingsTabView: View {
    @ObservedObject var state: GenshinLauncherState

    private let keys: [(String, String)] = [
        ("Tab / F1", "切换 键鼠游玩模式 ↔ 鼠标点击/打字模式（登录扫码时保持普通模式）"),
        ("Esc", "键鼠模式下退出键鼠模式；普通模式下触发返回"),
        ("按住 Option (⌥)", "键鼠模式下临时显示光标点击界面"),
        ("W / A / S / D", "角色移动"),
        ("鼠标移动 / 右键拖动", "镜头视角旋转"),
        ("鼠标左键", "普通攻击（长按重击）"),
        ("鼠标右键 / Shift", "冲刺 / 闪避"),
        ("Space（空格）", "跳跃 / 展开风之翼滑翔"),
        ("E / Q / F", "元素战技 / 元素爆发 / 交互拾取"),
        ("1 / 2 / 3 / 4", "切换小队角色 1–4"),
        ("M / B / C", "大地图 / 背包 / 角色面板"),
        ("⌘F / ⌘Q", "切换全屏 / 退出原神")
    ]

    private let gamepad: [(String, String)] = [
        ("左摇杆 / 右摇杆", "移动 / 视角旋转"),
        ("B / R2 (RT)", "普通攻击 / 蓄力重击"),
        ("A / R1 (RB)", "跳跃滑翔 / 冲刺闪避"),
        ("X / Y / L1 (LB)", "元素战技 / 元素爆发 / 交互拾取"),
        ("方向键 ↑ → ↓ ←", "切换角色 1 / 2 / 3 / 4"),
        ("Menu / Options", "派蒙菜单")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("画质与操控设置")
                    .font(.system(size: 19, weight: .bold))

                GroupBox("图形与分辨率") {
                    VStack(alignment: .leading, spacing: 11) {
                        Picker("渲染引擎：", selection: Binding(
                            get: { state.backend },
                            set: { state.requestBackendChange($0) }
                        )) {
                            ForEach(RenderBackend.allCases) { b in Text(b.title).tag(b) }
                        }
                        .pickerStyle(.radioGroup)

                        if state.backend == .angleExperimental {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text("ANGLE 实验性路径首次编译着色器耗时较长（数分钟）；日常使用建议选择 Vulkan 默认或 Vulkan 兼容。")
                                    .font(.system(size: 11))
                                    .foregroundColor(.orange)
                            }
                        }

                        Divider()

                        Picker("窗口分辨率：", selection: $state.resolution) {
                            ForEach(ResolutionOption.allCases) { r in Text(r.title).tag(r) }
                        }

                        if state.resolution == .custom {
                            HStack(spacing: 10) {
                                Text("宽：")
                                TextField("1280", value: $state.customWidth, format: .number)
                                    .textFieldStyle(.roundedBorder).frame(width: 85)
                                Text("高：")
                                TextField("720", value: $state.customHeight, format: .number)
                                    .textFieldStyle(.roundedBorder).frame(width: 85)
                            }
                        }

                        let resolved = state.resolveLaunchSize()
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(resolved.adjusted
                                 ? (resolved.reusedLocked
                                    ? "当前屏幕可用上限：\(resolved.maxW)×\(resolved.maxH)。已锁定稳定尺寸 \(resolved.width)×\(resolved.height)，避免 Dock/多屏微调触发重复编译。"
                                    : "当前屏幕可用上限：\(resolved.maxW)×\(resolved.maxH)。启动时将自动等比缩小并锁定为 \(resolved.width)×\(resolved.height)，避免系统压缩导致点击错位。")
                                 : "当前屏幕可用窗口上限：\(resolved.maxW)×\(resolved.maxH)。")
                                .font(.system(size: 11))
                                .foregroundColor(resolved.adjusted ? .orange : .secondary)
                            if !state.lockedFittedSizes.isEmpty {
                                Spacer()
                                Button("重新适配屏幕") { state.resetLockedWindowSizes() }
                                    .font(.system(size: 11))
                                    .controlSize(.small)
                            }
                        }

                        Toggle("开启视网膜高分采样（按屏幕上限，当前渲染：\(state.metalPixelSizeText)）", isOn: $state.retina2x)
                        Toggle("启动后自动全屏（游戏中可随时按 ⌘F 切换）", isOn: $state.launchFullscreen)

                        HStack {
                            Text(String(format: "界面 UI 缩放密度：%.2f", state.uiDensity))
                                .frame(width: 185, alignment: .leading)
                            Slider(value: $state.uiDensity, in: 1.5...3.0, step: 0.25)
                            Button("默认") { state.uiDensity = 2.0 }
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("音频与视角灵敏度") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("开启原神游戏音频（AudioToolbox 48kHz 立体声）", isOn: $state.audioEnabled)
                        HStack {
                            Text(String(format: "视角灵敏度：%.1fx", state.camSensitivity))
                                .frame(width: 145, alignment: .leading)
                            Slider(value: $state.camSensitivity, in: 0.5...3.0, step: 0.1)
                            Button("默认") { state.camSensitivity = 1.4 }
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox("原神键鼠操作键位") {
                    VStack(spacing: 5) {
                        ForEach(keys, id: \.0) { k, d in
                            HStack(alignment: .top) {
                                Text(k)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .frame(width: 155, alignment: .leading)
                                Text(d)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                Spacer()
                            }
                            if k != keys.last?.0 { Divider() }
                        }
                    }
                    .padding(8)
                }

                GroupBox("实体手柄映射（Xbox / PS4 / PS5 DualSense / Switch Pro 蓝牙或有线即插即用）") {
                    VStack(spacing: 5) {
                        ForEach(gamepad, id: \.0) { k, d in
                            HStack(alignment: .top) {
                                Text(k)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .frame(width: 155, alignment: .leading)
                                Text(d)
                                    .font(.system(size: 11.5))
                                    .foregroundColor(.secondary)
                                Spacer()
                            }
                            if k != gamepad.last?.0 { Divider() }
                        }
                    }
                    .padding(8)
                }
            }
            .padding(20)
        }
    }
}

// MARK: - Tab 3: Storage & Diagnostics

struct DiagnosticsTabView: View {
    @ObservedObject var state: GenshinLauncherState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("游戏数据与运行日志")
                .font(.system(size: 19, weight: .bold))

            GroupBox("原神资源包存储") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("存储路径：")
                            .frame(width: 72, alignment: .leading)
                        TextField("", text: $state.editingDataDir)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { _ = state.updateDataDir(state.editingDataDir) }
                            .onChange(of: state.editingDataDir) { val in
                                state.dataDirValidationError = GenshinLauncherState.validateDataDir(val)
                            }
                        if state.editingDataDir.trimmingCharacters(in: .whitespacesAndNewlines) != state.dataDir {
                            Button("应用") { _ = state.updateDataDir(state.editingDataDir) }
                                .disabled(state.dataDirValidationError != nil)
                        }
                        Button("选择...") { state.pickDataDir() }
                        Button("打开") { state.openDataDir() }
                        Button("默认") { _ = state.updateDataDir(GenshinLauncherState.defaultDataDir) }
                    }
                    if let err = state.dataDirValidationError {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                    }
                    HStack {
                        Text("已占用空间：\(state.dataDirSizeText)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("清理临时缓存（保留资源与账号）") { state.clearTempCache() }
                            .disabled(state.isRunning)
                    }
                    HStack(spacing: 18) {
                        Toggle("MoltenVK 详细日志", isOn: $state.mvkVerbose)
                        Toggle("Vulkan 调用追踪", isOn: $state.vkTrace)
                        Spacer()
                    }
                    .font(.system(size: 12))
                }
                .padding(6)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("实时运行日志（内存显示最近 \(state.logLines.count) 行 · 全量自动落盘）", systemImage: "terminal")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("打开日志目录") { state.openLogsDir() }
                    Button("复制日志") { state.copyLogs() }.disabled(state.logLines.isEmpty)
                    Button("导出日志...") { state.exportLogs() }.disabled(state.logLines.isEmpty && state.currentLogFilePath == nil)
                    Button("清空") { state.clearLogs() }.disabled(state.logLines.isEmpty)
                }

                if let logPath = state.currentLogFilePath {
                    Text("当前完整日志文件：\(logPath)（对外分享日志前请注意检查并脱敏设备/账号信息）")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(state.logLines.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(logColor(for: line))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(idx)
                            }
                        }
                        .padding(10)
                    }
                    .background(Color(red: 0.08, green: 0.09, blue: 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .onChange(of: state.logLines.count) { newCount in
                        if newCount > 0 { proxy.scrollTo(newCount - 1, anchor: .bottom) }
                    }
                }
            }
        }
        .padding(20)
    }

    private func logColor(for line: String) -> Color {
        if line.contains("CRASH") || line.contains("ERROR") || line.contains("failed") || line.contains("signal 11") {
            return Color(red: 1.0, green: 0.45, blue: 0.45)
        }
        if line.contains("vulkan:") || line.contains("MoltenVK") || line.contains("aaudio:") || line.contains("audio:") {
            return Color(red: 0.45, green: 0.85, blue: 1.0)
        }
        if line.contains("===") {
            return Color(red: 0.65, green: 0.95, blue: 0.55)
        }
        return Color(white: 0.88)
    }
}

// MARK: - AppKit Delegate & Entry Point

final class GenshinAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let state = GenshinLauncherState()
    var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()
        let hosting = NSHostingController(rootView: MainLauncherView(state: state))
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 610),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "原神 B服 — Apple Silicon 启动器"
        win.contentViewController = hosting
        win.minSize = NSSize(width: 820, height: 580)
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        self.window = win
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        if state.isRunning { state.stop() }
    }

    private func setupMenus() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "原神 B服")
        appMenu.addItem(withTitle: "退出 原神 B服 启动器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }
}

// MARK: - Single Instance Guard

final class SingleInstanceGuard {
    private var lockFd: Int32 = -1

    /// Ensures only one launcher instance runs at a time.
    /// If another instance is already running, brings it to the front and returns false.
    func acquireOrActivateExisting() -> Bool {
        let myPid = ProcessInfo.processInfo.processIdentifier
        let bundleId = Bundle.main.bundleIdentifier ?? "io.github.genshinbili.mac"

        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .filter { $0.processIdentifier != myPid && !$0.isTerminated }
        if let existing = others.first {
            existing.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            return false
        }

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        let lockPath = caches.appendingPathComponent("\(bundleId).lock").path
        let fd = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        if fd >= 0 {
            if flock(fd, LOCK_EX | LOCK_NB) != 0 {
                close(fd)
                if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                    .first(where: { $0.processIdentifier != myPid && !$0.isTerminated }) {
                    existing.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
                }
                return false
            }
            lockFd = fd
        }
        return true
    }

    deinit {
        if lockFd >= 0 {
            flock(lockFd, LOCK_UN)
            close(lockFd)
        }
    }
}

let singleInstanceGuard = SingleInstanceGuard()
if !singleInstanceGuard.acquireOrActivateExisting() {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = GenshinAppDelegate()
app.delegate = delegate
app.run()
