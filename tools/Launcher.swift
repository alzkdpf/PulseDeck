import AppKit
import CryptoKit

// Only real application bundles in standard locations. Never resolve a client-supplied path.
let fm = FileManager.default
let roots = ["/Applications","/System/Applications",fm.homeDirectoryForCurrentUser.path + "/Applications"]
let mode = CommandLine.arguments.dropFirst().first ?? ""
let target = CommandLine.arguments.dropFirst(2).first ?? ""
func reply(_ data: [String:Any]) -> Never {
    FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject:data,options:.withoutEscapingSlashes))
    exit(0)
}
func openURL(_ url: URL) -> Bool {
    let task = Process()
    task.executableURL = URL(fileURLWithPath:"/usr/bin/open")
    task.arguments = [url.isFileURL ? url.path : url.absoluteString]
    do {
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus == 0
    } catch {}
    return false
}
func launch(_ url: URL) -> Never {
    if openURL(url) { reply(["ok":true]) }
    reply(["ok":false,"error":"Mac에서 열 수 없습니다."])
}

private final class PermissionFileTile: NSView, NSDraggingSource {
    private let file: URL
    private let icon: NSImage

    init(file: URL) {
        self.file = file
        icon = NSWorkspace.shared.icon(forFile: file.path)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.cornerRadius = 10
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.borderWidth = 1
        let image = NSImageView(image: icon)
        image.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: "osascript")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        let hint = NSTextField(labelWithString: "이 파일을 시스템 설정의 앱 목록으로 끌어다 놓으세요")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        let labels = NSStackView(views: [title, hint])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        let content = NSStackView(views: [image, labels])
        content.spacing = 10
        content.alignment = .centerY
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            image.widthAnchor.constraint(equalToConstant: 32),
            image.heightAnchor.constraint(equalToConstant: 32),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        toolTip = file.path
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {}

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(NSRect(x: location.x - 20, y: location.y - 20, width: 40, height: 40), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

private final class PermissionGuide: NSObject, NSWindowDelegate {
    private let file = URL(fileURLWithPath: "/usr/bin/osascript")
    private let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 485, height: 275),
                                styleMask: [.titled, .closable, .utilityWindow],
                                backing: .buffered, defer: false)

    func show() {
        panel.title = "PulseDeck Mac 제어 권한"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.delegate = self

        let instruction = NSTextField(wrappingLabelWithString:
            "1. 함께 열린 시스템 설정에서 ‘기기 제어 및 데이터 접근’ 앱 목록을 찾으세요. 일부 macOS에서는 ‘손쉬운 사용’으로 표시됩니다.")
        let next = NSTextField(wrappingLabelWithString:
            "2. 위 파일을 목록에 놓고 osascript 옆 스위치를 켜세요. 그런 다음 iPad에서 권한 진단을 다시 누르세요.")
        let fallback = NSTextField(wrappingLabelWithString:
            "드롭이 되지 않으면 경로를 복사한 뒤 설정 목록의 + → ⌘⇧G에서 붙여넣으세요.")
        fallback.textColor = .secondaryLabelColor
        fallback.font = .systemFont(ofSize: 11)
        let tile = PermissionFileTile(file: file)
        let settingsButton = NSButton(title: "시스템 설정 열기", target: self, action: #selector(openSettings))
        let copyButton = NSButton(title: "경로 복사", target: self, action: #selector(copyPath(_:)))
        let buttons = NSStackView(views: [settingsButton, copyButton])
        buttons.spacing = 8
        let stack = NSStackView(views: [instruction, tile, next, fallback, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let content = panel.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            instruction.widthAnchor.constraint(equalTo: stack.widthAnchor),
            next.widthAnchor.constraint(equalTo: stack.widthAnchor),
            fallback.widthAnchor.constraint(equalTo: stack.widthAnchor),
            tile.widthAnchor.constraint(equalTo: stack.widthAnchor),
            tile.heightAnchor.constraint(equalToConstant: 60),
        ])
        openSettings()
        if let screen = NSScreen.main {
            panel.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.minX + 24, y: screen.visibleFrame.maxY - 64))
        }
        panel.orderFrontRegardless()
    }

    @objc private func openSettings() {
        NSWorkspace.shared.open(settings)
    }

    @objc private func copyPath(_ sender: NSButton) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(file.path, forType: .string)
        sender.title = "복사됨"
    }

    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
}

if mode == "permissions" {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let guide = PermissionGuide()
    guide.show()
    withExtendedLifetime(guide) { app.run() }
    exit(0)
}

if mode == "switchApp" {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    for window in windows where window[kCGWindowLayer as String] as? Int == 0 {
        guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != front,
              let app = NSRunningApplication(processIdentifier: pid),
              app.activationPolicy == .regular, !app.isHidden, let url = app.bundleURL else { continue }
        guard openURL(url) else { reply(["ok":false,"error":"Mac에서 전환 대상 앱을 열지 못했습니다."]) }
        for _ in 0..<10 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                reply(["ok":true])
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow:0.1))
        }
        reply(["ok":false,"error":"앱 열기 요청은 성공했지만 전환 대상이 활성화되지 않았습니다."])
    }
    reply(["ok":false,"error":"전환할 다른 앱 창이 없습니다. Mac에서 두 앱을 열어 주세요."])
}

if mode == "hideApps" || mode == "restoreApps" {
    // NSRunningApplication changes are delivered through the AppKit run loop.
    let helper = NSApplication.shared
    helper.setActivationPolicy(.accessory)
    helper.finishLaunching()
    func waitForState(_ targets: [NSRunningApplication], hidden: Bool) {
        let deadline = Date(timeIntervalSinceNow:1)
        while Date() < deadline && targets.contains(where:{ !$0.isTerminated && $0.isHidden != hidden }) {
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.04))
        }
    }
    struct HiddenApp: Codable, Equatable {
        let pid: pid_t
        let launched: Date
        init?(_ app: NSRunningApplication) {
            guard let date = app.launchDate else { return nil }
            pid = app.processIdentifier
            launched = date
        }
    }
    let file = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        .appendingPathComponent("hidden-apps.json")
    var saved = (try? JSONDecoder().decode([HiddenApp].self, from: Data(contentsOf:file))) ?? []
    do {
        if mode == "hideApps" {
            let visible = NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular && !$0.isHidden && !$0.isTerminated
            }
            saved = saved.filter { NSRunningApplication(processIdentifier:$0.pid).flatMap(HiddenApp.init) == $0 }
            for app in visible {
                if let identity = HiddenApp(app), !saved.contains(identity) { saved.append(identity) }
            }
            try JSONEncoder().encode(saved).write(to:file, options:.atomic)
            for app in visible { _ = app.hide() }
            waitForState(visible,hidden:true)
            let hidden = visible.filter { $0.isHidden }
            saved.removeAll { identity in
                visible.contains { $0.processIdentifier == identity.pid && !$0.isHidden }
            }
            try JSONEncoder().encode(saved).write(to:file,options:.atomic)
            if !visible.isEmpty && hidden.isEmpty {
                reply(["ok":false,"error":"Mac에서 앱 창을 숨기지 못했습니다."])
            }
        } else {
            let targets = saved.compactMap { identity -> NSRunningApplication? in
                guard let app = NSRunningApplication(processIdentifier:identity.pid),
                      HiddenApp(app) == identity, app.isHidden else { return nil }
                return app
            }
            for app in targets { _ = app.unhide() }
            waitForState(targets,hidden:false)
            let remaining = targets.filter { $0.isHidden && !$0.isTerminated }.compactMap(HiddenApp.init)
            try JSONEncoder().encode(remaining).write(to:file, options:.atomic)
            if !remaining.isEmpty {
                reply(["ok":false,"error":"일부 앱 창을 복원하지 못했습니다. 다시 시도하세요."])
            }
        }
        reply(["ok":true])
    } catch {
        reply(["ok":false,"error":"숨긴 앱 상태를 저장하지 못했습니다."])
    }
}

if mode == "openWebsite" {
    guard target.utf8.count <= 2048, target.hasPrefix("https://"),
          !target.dropFirst(8).prefix(while: { !"?#".contains($0) }).contains("://"),
          !target.contains("\\"), target.rangeOfCharacter(from:.whitespacesAndNewlines) == nil,
          let u = URL(string:target), u.host?.isEmpty == false, u.user == nil, u.password == nil
    else { reply(["ok":false,"error":"로그인 정보가 없는 HTTPS 주소만 지원합니다."]) }
    launch(u)
}
func icon(_ path:String) -> String? {
    let image = NSWorkspace.shared.icon(forFile:path)
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:64,pixelsHigh:64,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
          let context = NSGraphicsContext(bitmapImageRep:bitmap) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    image.draw(in:NSRect(x:0,y:0,width:64,height:64))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using:.png,properties:[:]).map { "data:image/png;base64,"+$0.base64EncodedString() }
}
var apps = [[String:String]]()
var room = 5_500_000
func scan(_ folder:URL, depth:Int) {
    guard folder.resolvingSymlinksInPath().path == folder.path,
          let urls = try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey,.isPackageKey],options:.skipsHiddenFiles) else { return }
    for url in urls {
        guard let attrs = try? url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey,.isPackageKey]),
              attrs.isDirectory == true, attrs.isSymbolicLink == false else { continue }
        if url.pathExtension.lowercased() != "app" {
            if depth > 0 && attrs.isPackage != true { scan(url,depth:depth-1) }
            continue
        }
        guard let bundle = Bundle(url:url),let bundleID = bundle.bundleIdentifier,
              let exe = bundle.executableURL, fm.isExecutableFile(atPath:exe.path),
              bundle.object(forInfoDictionaryKey:"LSBackgroundOnly") as? Bool != true else { continue }
        let id = SHA256.hash(data:Data((url.path+"\n"+bundleID).utf8)).map { String(format:"%02x",$0) }.joined()
        if mode == "launchApp" && id == target { launch(url) }
        if mode == "listApps" && apps.count < 1500 {
            let label = fm.displayName(atPath:url.path)
            var item = ["id":id,"name":String((label.hasSuffix(".app") ? String(label.dropLast(4)) : label).prefix(100)), "alias":String(url.deletingPathExtension().lastPathComponent.prefix(100))]
            if room > 0, let png = autoreleasepool(invoking:{icon(url.path)}) {
                item["image"] = png
                room -= png.utf8.count
            }
            apps.append(item)
        }
    }
}
for path in roots { scan(URL(fileURLWithPath:path),depth:2) }
if mode == "listApps" {
    reply(["ok":true,"apps":apps.sorted { $0["name"]!.localizedStandardCompare($1["name"]!) == .orderedAscending }])
}
reply(["ok":false,"error":"설치된 앱을 찾을 수 없습니다. 목록을 새로고침하세요."])
