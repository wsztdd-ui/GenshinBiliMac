// SPDX-License-Identifier: GPL-2.0-or-later
// GenshinBiliMac — 原神 B服 Apple Silicon 原生启动器（基于 Husk 兼容层）

import AppKit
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
    case validBilibili(version: String?)
    case validGenericGenshin(version: String?)
    case invalid(reason: String)

    var badgeText: String {
        switch self {
        case .none:
            return "未选择安装包"
        case .checking:
            return "正在校验安装包..."
        case .validBilibili(let v):
            return v != nil ? "已校验 · 原神 B服 v\(v!) (ARM64)" : "已校验 · 原神 B服 (ARM64)"
        case .validGenericGenshin(let v):
            return v != nil ? "原神 ARM64 v\(v!)（非典型 B服文件名）" : "原神 ARM64 安装包"
        case .invalid(let r):
            return r
        }
    }

    var badgeColor: Color {
        switch self {
        case .none:                return .orange
        case .checking:            return .blue
        case .validBilibili:       return .green
        case .validGenericGenshin: return .teal
        case .invalid:             return .red
        }
    }

    var canLaunch: Bool {
        switch self {
        case .validBilibili, .validGenericGenshin: return true
        default: return false
        }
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
    @Published var dataDirSizeText: String = "计算中..."
    @Published var alertMessage: String? = nil

    let gpuName: String
    let memoryGB: Int

    private var process: Process?
    private var outputPipe: Pipe?
    private var timer: Timer?
    private let defaults = UserDefaults.standard
    private let maxLogLines = 1500
    private var isLoading = true
    private var scanToken = 0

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
        self.dataDir = savedData.isEmpty ? Self.defaultDataDir : savedData
        self.mvkVerbose = defaults.bool(forKey: "gb_mvkVerbose")
        self.vkTrace = defaults.bool(forKey: "gb_vkTrace")

        self.isLoading = false

        // Auto-discover Bilibili Genshin APK in ~/Downloads if none saved or saved path vanished.
        // Enumerating Downloads on the main thread can block launch for a long time (huge or
        // cloud/FUSE-backed folders, or a pending TCC prompt), so scan on a background queue.
        if apkPath.isEmpty || !FileManager.default.fileExists(atPath: apkPath) {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let found = Self.scanDownloadsForGenshinAPK() else { return }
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

    var displayWidth: Int { isRunning && launchedWidth > 0 ? launchedWidth : effectiveWidth }
    var displayHeight: Int { isRunning && launchedHeight > 0 ? launchedHeight : effectiveHeight }

    var metalPixelSizeText: String {
        let s = retina2x ? Int(NSScreen.main?.backingScaleFactor ?? 2) : 1
        return "\(effectiveWidth * s) × \(effectiveHeight * s) px"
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

    static func scanDownloadsForGenshinAPK() -> String? {
        let fm = FileManager.default
        let searchDirs = [
            fm.urls(for: .downloadsDirectory, in: .userDomainMask).first,
            fm.urls(for: .desktopDirectory, in: .userDomainMask).first
        ].compactMap { $0 }

        var candidates: [(URL, Date)] = []
        // Bound the scan so a slow mount cannot keep a worker busy indefinitely.
        let deadline = Date().addingTimeInterval(3)
        for dir in searchDirs {
            guard Date() < deadline else { break }
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in items where url.pathExtension.lowercased() == "apk" {
                guard Date() < deadline else { break }
                let name = url.lastPathComponent.lowercased()
                let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                let size = vals?.fileSize ?? 0
                // Genshin APKs are > 200 MB and typically named ys_*.apk / yuanshen / genshin / bilibili
                if size > 150_000_000 && (name.hasPrefix("ys_") || name.contains("yuanshen") || name.contains("genshin") || name.contains("bilibili")) {
                    candidates.append((url, vals?.contentModificationDate ?? .distantPast))
                }
            }
        }
        candidates.sort { $0.1 > $1.1 }
        return candidates.first?.0.path
    }

    func autoScanAPK() {
        guard !isScanningAPK else { return }
        isScanningAPK = true
        scanToken += 1
        let token = scanToken

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Self.scanDownloadsForGenshinAPK()
            DispatchQueue.main.async {
                guard let self, self.scanToken == token else { return }
                self.isScanningAPK = false
                if let found {
                    self.apkPath = found
                } else {
                    self.alertMessage = "未在「下载」或「桌面」目录自动发现原神 B服安装包（ys_*.apk）。\n\n请手动点击「选择 APK」指定文件，或点击「下载 B服官方 APK」前往 B站游戏中心获取。"
                }
            }
        }

        // The directory call itself can block behind a pending TCC prompt; never leave the UI stuck.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.scanToken == token, self.isScanningAPK else { return }
            self.isScanningAPK = false
            self.alertMessage = "扫描超时：下载目录响应缓慢（可能需要授予「下载文件夹」访问权限）。\n\n请点击「选择 APK」手动指定文件。"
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
            // Fast central-directory listing via /usr/bin/zipinfo -1 (takes < 50 ms even on 500 MB APK)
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

            let hasArm64Yuanshen = output.contains("lib/arm64-v8a/libyuanshen.so")
            let hasBiliSDK = output.contains("assets/bili") || output.contains("bilibili") || output.contains("gsc_") || URL(fileURLWithPath: path).lastPathComponent.lowercased().contains("ys_")

            // Extract version like 7.2.0 from filename if present
            var version: String? = nil
            let fname = URL(fileURLWithPath: path).lastPathComponent
            if let range = fname.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) {
                version = String(fname[range])
            }

            let result: ApkValidation
            if zipStatus != 0 || output.isEmpty {
                result = .invalid(reason: "无法读取 APK 压缩结构（文件可能已损坏或不是 APK）")
            } else if !hasArm64Yuanshen {
                result = .invalid(reason: "非原神 ARM64 安装包（缺少 libyuanshen.so）")
            } else if hasBiliSDK {
                result = .validBilibili(version: version)
            } else {
                result = .validGenericGenshin(version: version)
            }

            DispatchQueue.main.async {
                if self.apkPath == path {
                    self.apkValidation = result
                }
            }
        }
    }

    // MARK: - Quality Presets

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
            backend = .angleExperimental; resolution = .p720; retina2x = false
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

    // MARK: - Launch / Stop

    func launch() {
        guard !isRunning else { return }
        guard apkValidation.canLaunch else {
            alertMessage = "请先选择有效的《原神》B服 Android ARM64 安装包（.apk）。"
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

        let fitted = Self.fitContentSize(effectiveWidth, effectiveHeight)
        let launchW = fitted.width
        let launchH = fitted.height
        let pixelScale = retina2x ? Int(NSScreen.main?.backingScaleFactor ?? 2) : 1
        let pixelSizeText = "\(launchW * pixelScale) × \(launchH * pixelScale) px"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: paths.runtimeBinary)
        proc.arguments = [apkPath, "\(launchW)", "\(launchH)", String(format: "%.2f", uiDensity)]

        var env = ProcessInfo.processInfo.environment
        for k in ["TL_AUDIO_MUTE", "TL_NO_ZEROCOPY", "TL_FULLSCREEN", "TL_VK_TRACE", "TL_VERBOSE", "MVK_CONFIG_LOG_LEVEL"] {
            env.removeValue(forKey: k)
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

        logLines = [
            "=== 原神 B服 启动日志 (\(Self.timestampNow())) ===",
            "安装包: \(apkFileName) (\(apkSizeText))",
            "图形: \(backend.shortName) | 窗口: \(launchW)×\(launchH) | Retina: \(retina2x ? "2x" : "1x") (\(pixelSizeText))",
            "数据目录: \(dataDir)",
            "音频: \(audioEnabled ? "开启 (AudioToolbox 48kHz)" : "静音") | 视角灵敏度: \(String(format: "%.1fx", camSensitivity))",
            ""
        ]
        if fitted.adjusted {
            logLines.insert("注意: 当前屏幕可用区域无法容纳 \(effectiveWidth)×\(effectiveHeight)，已自动等比调整为 \(launchW)×\(launchH)（避免窗口被系统压缩造成鼠标点击错位）。", at: 2)
        }
        launchedWidth = launchW
        launchedHeight = launchH
        lastExitStatus = nil
        elapsedSeconds = 0

        let fh = pipe.fileHandleForReading
        fh.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) {
                let parts = text.components(separatedBy: .newlines)
                DispatchQueue.main.async { self?.appendLogs(parts) }
            }
        }

        proc.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self else { return }
                self.outputPipe?.fileHandleForReading.readabilityHandler = nil
                self.isRunning = false
                self.timer?.invalidate()
                self.timer = nil
                self.lastExitStatus = p.terminationStatus
                if p.terminationStatus == 0 || (p.terminationReason == .uncaughtSignal && p.terminationStatus == SIGTERM) {
                    self.statusText = "原神已正常退出"
                } else {
                    self.statusText = "进程异常退出（退出码 \(p.terminationStatus)），请查看日志"
                }
                self.appendLogs(["", "=== 进程结束 (status=\(p.terminationStatus)) ==="])
                self.process = nil
                self.refreshDataDirSize()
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
            alertMessage = "启动失败：\(error.localizedDescription)"
        }
    }

    func stop() {
        guard let proc = process, proc.isRunning else { return }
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
            try? logLines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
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
        if panel.runModal() == .OK, let url = panel.url { dataDir = url.path }
    }

    func openDataDir() {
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
        let fm = FileManager.default
        let cacheDirs = [
            URL(fileURLWithPath: dataDir).appendingPathComponent("cache"),
            URL(fileURLWithPath: dataDir).appendingPathComponent("code_cache"),
            URL(fileURLWithPath: dataDir).appendingPathComponent("sdcard/Android/data/\(Self.genshinPackage)/cache")
        ]
        var cleared = 0
        for dir in cacheDirs where fm.fileExists(atPath: dir.path) {
            if (try? fm.removeItem(at: dir)) != nil { cleared += 1 }
        }
        refreshDataDirSize()
        alertMessage = cleared > 0 ? "已清理 \(cleared) 个临时缓存目录（已下载的游戏资源包与登录态已保留）。" : "当前没有可清理的临时缓存。"
    }

    func refreshDataDirSize() {
        let path = dataDir
        dataDirSizeText = "计算中..."
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard fm.fileExists(atPath: path) else {
                DispatchQueue.main.async {
                    if self.dataDir == path { self.dataDirSizeText = "尚未下载（首次启动自动创建）" }
                }
                return
            }
            var total: Int64 = 0
            if let e = fm.enumerator(
                at: URL(fileURLWithPath: path),
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let url as URL in e {
                    if let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                       v.isRegularFile == true, let sz = v.fileSize {
                        total += Int64(sz)
                    }
                }
            }
            let text = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
            DispatchQueue.main.async {
                if self.dataDir == path { self.dataDirSizeText = text }
            }
        }
    }

    static func timestampNow() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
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
                Text("\(state.backend.shortName) · \(state.displayWidth)×\(state.displayHeight)\(state.retina2x ? " (2x Retina)" : " (1x)") · \(state.audioEnabled ? "音频开启" : "已静音")")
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
                                title: "2K 视网膜",
                                detail: "720p × 2x Retina",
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
                        Picker("渲染引擎：", selection: $state.backend) {
                            ForEach(RenderBackend.allCases) { b in Text(b.title).tag(b) }
                        }
                        .pickerStyle(.radioGroup)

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

                        let (maxW, maxH) = GenshinLauncherState.maxFittingContentSize()
                        let fitted = GenshinLauncherState.fitContentSize(state.effectiveWidth, state.effectiveHeight)
                        Text(fitted.adjusted
                             ? "当前屏幕可用窗口上限：\(maxW)×\(maxH)。启动时会自动等比缩小到 \(fitted.width)×\(fitted.height)，避免窗口被系统压缩导致点击错位。"
                             : "当前屏幕可用窗口上限：\(maxW)×\(maxH)。")
                            .font(.system(size: 11))
                            .foregroundColor(fitted.adjusted ? .orange : .secondary)

                        Toggle("开启 Retina 2x 视网膜采样（当前渲染：\(state.metalPixelSizeText)）", isOn: $state.retina2x)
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
                        TextField("", text: $state.dataDir)
                            .textFieldStyle(.roundedBorder)
                        Button("选择...") { state.pickDataDir() }
                        Button("打开") { state.openDataDir() }
                        Button("默认") { state.dataDir = GenshinLauncherState.defaultDataDir }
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
                    Label("实时运行日志（最近 \(state.logLines.count) 行）", systemImage: "terminal")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("复制日志") { state.copyLogs() }.disabled(state.logLines.isEmpty)
                    Button("导出日志...") { state.exportLogs() }.disabled(state.logLines.isEmpty)
                    Button("清空") { state.clearLogs() }.disabled(state.logLines.isEmpty)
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

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = GenshinAppDelegate()
app.delegate = delegate
app.run()
