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
            let hidden = visible.reduce(0) { count, app in count + (app.hide() ? 1 : 0) }
            if !visible.isEmpty && hidden == 0 {
                reply(["ok":false,"error":"Mac에서 앱 창을 숨기지 못했습니다."])
            }
        } else {
            let remaining = saved.filter { identity in
                guard let app = NSRunningApplication(processIdentifier:identity.pid),
                      HiddenApp(app) == identity, app.isHidden else { return false }
                return !app.unhide()
            }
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
