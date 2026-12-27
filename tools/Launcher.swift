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
func launch(_ url: URL) -> Never {
    let task = Process()
    task.executableURL = URL(fileURLWithPath:"/usr/bin/open")
    task.arguments = [url.isFileURL ? url.path : url.absoluteString]
    do {
        try task.run()
        task.waitUntilExit()
        if task.terminationStatus == 0 { reply(["ok":true]) }
    } catch {}
    reply(["ok":false,"error":"Mac에서 열 수 없습니다."])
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
