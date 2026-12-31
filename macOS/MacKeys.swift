import AppKit
import SwiftUI

struct MacBinding: Codable, Identifiable {
    var id = UUID().uuidString
    var action: String?
    var icon: String?
    static let symbols = ["keyboard","command","magnifyingglass","macwindow.on.rectangle","desktopcomputer","lock","bolt.fill","star.fill","heart.fill","house","folder","doc","doc.on.doc","clipboard","scissors","square.and.arrow.down","arrow.uturn.backward","arrow.uturn.forward","camera","viewfinder","mic","speaker.wave.2","playpause.fill","music.note","globe","safari","terminal","chevron.left.forwardslash.chevron.right","message","envelope","calendar","clock","pencil","paintbrush","gearshape","plus.circle"]
    var symbol: String {
        if let icon, Self.symbols.contains(icon) { return icon }
        switch action {
        case "spotlight": return "magnifyingglass"
        case "switchApp": return "macwindow.on.rectangle"
        case "showDesktop": return "desktopcomputer"
        case "lockScreen": return "lock"
        default: return "keyboard"
        }
    }
    var name = ""
    var keys = ""
    var code: UInt16 = 0
    var flags: UInt64 = 0

    static func defaults() -> [Self] {
        [Self(action:"spotlight", name:"Spotlight", keys:"⌘ Space", code:49, flags:CGEventFlags.maskCommand.rawValue),
         Self(action:"switchApp", name:"앱 전환", keys:"⌘ Tab", code:48, flags:CGEventFlags.maskCommand.rawValue),
         Self(action:"showDesktop", name:"데스크탑 보기", keys:"F11", code:103, flags:0),
         Self(action:"lockScreen", name:"Mac 화면 잠금", keys:"⌃ ⌘ Q", code:12,
              flags:CGEventFlags([.maskControl,.maskCommand]).rawValue)]
    }

    mutating func record(_ event: NSEvent) -> Bool {
        let functions: [UInt16] = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
        let special: [UInt16:String] = [49:"Space",48:"Tab",36:"Return",51:"⌫",117:"⌦",123:"←",124:"→",125:"↓",126:"↑",115:"Home",119:"End",116:"Page Up",121:"Page Down",76:"Enter"]
        // A Korean input source returns e.g. ㅏ for the physical K key.
        let letters: [UInt16:String] = [0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",31:"O",32:"U",34:"I",35:"P",37:"L",38:"J",40:"K",45:"N",46:"M"]
        let mods = event.modifierFlags.intersection([.control,.option,.shift,.command])
        let key: String
        if let n = functions.firstIndex(of:event.keyCode) {
            key = "F" + String(n+1)
        } else {
            guard !mods.intersection([.command,.option,.control]).isEmpty,
                  let text = special[event.keyCode] ?? letters[event.keyCode] ?? event.characters(byApplyingModifiers: []),
                  !text.isEmpty, text.rangeOfCharacter(from:.controlCharacters) == nil else { return false }
            key = text.uppercased()
        }
        var labels = [String]()
        var mask = CGEventFlags()
        for (modifier,flag,label): (NSEvent.ModifierFlags,CGEventFlags,String) in [
            (.control,.maskControl,"⌃"),(.option,.maskAlternate,"⌥"),(.shift,.maskShift,"⇧"),(.command,.maskCommand,"⌘")
        ] where mods.contains(modifier) {
            labels.append(label)
            mask.insert(flag)
        }
        code = event.keyCode
        flags = mask.rawValue
        keys = (labels + [key]).joined(separator:" ")
        return true
    }

    func post() -> Bool {
        guard CGPreflightPostEventAccess(),
              let down = CGEvent(keyboardEventSource:nil, virtualKey:code, keyDown:true),
              let up = CGEvent(keyboardEventSource:nil, virtualKey:code, keyDown:false) else { return false }
        var mask = CGEventFlags(rawValue:flags)
        if (96...113).contains(code) || [64,79,80,90,118,120,122].contains(code) {
            mask.insert(.maskSecondaryFn)
        }
        // The app switcher waits for a separate Command release to commit the selection.
        let modifiers: [(CGEventFlags,CGKeyCode)] = [(.maskControl,59),(.maskAlternate,58),(.maskShift,56),(.maskCommand,55)]
        let held = modifiers.filter { mask.contains($0.0) }
        var active = CGEventFlags()
        func modifier(_ code: CGKeyCode, _ pressed: Bool) {
            let e = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:pressed)
            e?.type = .flagsChanged
            e?.flags = active
            e?.post(tap:.cghidEventTap)
        }
        for (flag,key) in held { active.insert(flag); modifier(key,true) }
        down.flags = mask
        up.flags = mask
        down.post(tap:.cghidEventTap)
        up.post(tap:.cghidEventTap)
        for (flag,key) in held.reversed() { active.remove(flag); modifier(key,false) }
        return true
    }
}

// The app is the sole owner of the bindings. The authenticated server can list
// display metadata or submit one current ID. No key codes come from the iPad.
final class MacKeys: ObservableObject {
    static let shared = MacKeys()
    @Published private(set) var items: [MacBinding]
    @Published var error = ""
    private let storage = "macControl.bindings.v1"
    private var listener: DispatchSourceRead?
    private let queue = DispatchQueue(label:"PulseDeck.macKeys")
    private init() {
        items = UserDefaults.standard.data(forKey:storage).flatMap {
            try? JSONDecoder().decode([MacBinding].self,from:$0)
        } ?? MacBinding.defaults()
        listen()
    }

    func save(_ values: [MacBinding]) {
        guard let data = try? JSONEncoder().encode(values) else { return }
        UserDefaults.standard.set(data,forKey:storage)
        items = values
    }

    // Same auxiliary events as the Mac keyboard. macOS selects the Now Playing app.
    private func mediaKey(_ code: Int) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        func event(_ state: Int) -> CGEvent? {
            let flags = state << 8
            return NSEvent.otherEvent(with:.systemDefined, location:.zero,
                modifierFlags:NSEvent.ModifierFlags(rawValue:UInt(flags)),
                timestamp:ProcessInfo.processInfo.systemUptime, windowNumber:0,
                context:nil, subtype:8, data1:(code << 16) | flags, data2:-1)?.cgEvent
        }
        guard let down = event(0xA), let up = event(0xB) else { return false }
        down.post(tap:.cghidEventTap)
        up.post(tap:.cghidEventTap)
        return true
    }

    func reply(_ request: String) -> Data {
        if request == "status" {
            let ok = CGPreflightPostEventAccess()
            return Data((ok ? "true" : "false").utf8)
        }
        if request == "list" {
            let rows = items.map { item in
                var row = ["id":item.id,"keys":item.keys,"name":item.name]
                row["action"] = item.action
                row["icon"] = item.symbol
                return row
            }
            return (try? JSONEncoder().encode(rows)) ?? Data()
        }
        let response: [String:Any]
        if let code = ["playPause":16,"nextTrack":17,"previousTrack":18][request] {
            response = mediaKey(code) ? ["ok":true] :
                ["ok":false,"error":"Mac에서 PulseDeck의 키 입력 권한을 확인하세요."]
        } else if let item = items.first(where: { $0.id == request }) {
            response = item.post() ? ["ok":true] :
                ["ok":false,"error":"Mac의 PulseDeck → Mac 제어에서 키 입력 권한을 허용하세요."]
        } else {
            response = ["ok":false,"error":"단축키가 변경되었습니다. 새 목록에서 다시 눌러 주세요."]
        }
        return (try? JSONSerialization.data(withJSONObject:response)) ?? Data()
    }

    private func listen() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path:"Library/Application Support/PulseDeck/runtime")
        let path = dir.appending(path:"mac-keys.sock").path
        let fd = socket(AF_UNIX,SOCK_STREAM,0)
        guard fd >= 0 else { error = "단축키 통신을 시작할 수 없습니다."; return }
        defer { if listener == nil { close(fd) } }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(size)
        let bytes = Array(path.utf8) + [UInt8(0)]
        guard bytes.count <= MemoryLayout.size(ofValue:address.sun_path) else { error = "단축키 소켓 경로가 너무 깁니다."; return }
        withUnsafeMutableBytes(of:&address.sun_path) { $0.copyBytes(from:bytes) }
        do { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true) }
        catch { self.error = error.localizedDescription; return }
        unlink(path)
        let result = withUnsafePointer(to:&address) { ptr in
            ptr.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.bind(fd,$0,size) }
        }
        guard result == 0, chmod(path,0o600) == 0, Darwin.listen(fd,8) == 0 else {
            error = "단축키 통신 오류 · " + String(cString:strerror(errno)); return
        }
        let source = DispatchSource.makeReadSource(fileDescriptor:fd,queue:queue)
        source.setEventHandler { [weak self] in
            let client = accept(fd,nil,nil)
            guard client >= 0 else { return }
            defer { close(client) }
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(client,&uid,&gid) == 0, uid == getuid() else { return }
            var timeout = timeval(tv_sec:1,tv_usec:0)
            setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout.size(ofValue:timeout)))
            setsockopt(client,SOL_SOCKET,SO_SNDTIMEO,&timeout,socklen_t(MemoryLayout.size(ofValue:timeout)))
            var one: Int32 = 1
            setsockopt(client,SOL_SOCKET,SO_NOSIGPIPE,&one,4)
            var buffer = [UInt8](repeating:0,count:37)
            let n = recv(client,&buffer,37,MSG_WAITALL)
            guard n == 4 || n == 6 || n == 9 || n == 13 || n == 36 else { return }
            let request = String(decoding:buffer.prefix(n),as:UTF8.self)
            if request != "list" && request != "status" {
                var pid: pid_t = 0
                var len = socklen_t(MemoryLayout.size(ofValue:pid))
                guard getsockopt(client,SOL_LOCAL,LOCAL_PEERPID,&pid,&len) == 0,
                      pid == serverPID() else { return }
            }
            guard let data = DispatchQueue.main.sync(execute:{ self?.reply(request) }) else { return }
            data.withUnsafeBytes { raw in
                var offset = 0
                while offset < raw.count {
                    let written = Darwin.write(client,raw.baseAddress!.advanced(by:offset),raw.count-offset)
                    guard written > 0 else { return }
                    offset += written
                }
            }
        }
        source.setCancelHandler { close(fd) }
        listener = source
        source.resume()
    }
}

struct MacKeyPanel: View {
    @ObservedObject var store = MacKeys.shared
    @State private var edit: MacBinding?
    @State private var removal: MacBinding?
    @State private var allowed = CGPreflightPostEventAccess()
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Mac 제어").font(.title3.bold())
                Spacer()
                Button { edit = MacBinding() } label: { Label("단축키 추가",systemImage:"plus") }
                    .buttonStyle(.borderedProminent).disabled(store.items.count >= 100)
            }
            Text("저장하면 연결된 iPad 홈에 표시됩니다. 단축키는 Mac에서 현재 활성화된 앱에 전달됩니다.")
                .font(.callout).foregroundStyle(.secondary)
            if !store.error.isEmpty { Text(store.error).foregroundStyle(.orange) }
            if allowed {
                Label("키 입력 권한 허용됨",systemImage:"checkmark.circle").foregroundStyle(.green)
            } else {
                Button("키 입력 권한 설정") {
                    if !CGRequestPostEventAccess(), let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                    allowed = CGPreflightPostEventAccess()
                }
                Text("손쉬운 사용에서 PulseDeck을 허용하세요. 이미 허용했다면 앱을 완전히 종료한 뒤 다시 여세요.").font(.caption).foregroundStyle(.orange)
            }
            ForEach(store.items) { item in
                HStack {
                    Image(systemName:item.symbol).frame(width:24).foregroundStyle(.mint)
                    Text(item.name).lineLimit(1)
                    Spacer()
                    Text(item.keys).font(.body.monospaced()).padding(5).background(.quaternary,in:.rect(cornerRadius:5))
                    Button("변경") { edit = item }
                    if item.action == nil {
                        Button(role:.destructive) { removal = item } label: { Image(systemName:"trash") }.help("삭제")
                    }
                }
            }
            Text("모든 창 숨기기와 숨긴 앱 복원은 시스템 제어를 사용합니다.").font(.caption).foregroundStyle(.secondary)
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            allowed = CGPreflightPostEventAccess()
        }
        .sheet(item:$edit) { item in MacKeyEditor(store:store,draft:item) }
        .alert("단축키를 삭제할까요?",isPresented:Binding(get:{ removal != nil },set:{ if !$0 { removal = nil } }),presenting:removal) { item in
            Button("삭제",role:.destructive) { store.save(store.items.filter { $0.id != item.id }) }
            Button("취소",role:.cancel) {}
        } message: { item in Text("iPad 홈에서도 ‘" + item.name + "’ 버튼이 사라집니다.") }
    }
}

private struct MacKeyEditor: View {
    @ObservedObject var store: MacKeys
    @State var draft: MacBinding
    @Environment(\.dismiss) private var dismiss
    @State private var monitor: Any?
    @State private var note = ""
    private var name: String { draft.name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var duplicate: Bool { store.items.contains { $0.id != draft.id && ($0.name == name || ($0.code == draft.code && $0.flags == draft.flags)) } }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Mac 제어 단축키").font(.title2.bold())
            TextField("버튼 이름 (최대 24자)",text:$draft.name).disabled(draft.action != nil || monitor != nil)
            Text("버튼 아이콘").font(.headline)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:5),count:9),spacing:6) {
                ForEach(MacBinding.symbols,id:\.self) { symbol in
                    Button { draft.icon = symbol } label: {
                        Image(systemName:symbol).font(.system(size:16)).frame(width:34,height:31)
                            .foregroundStyle(draft.symbol == symbol ? Color.black : .primary)
                            .background(draft.symbol == symbol ? Color.mint : Color.secondary.opacity(0.12),in:.rect(cornerRadius:7))
                    }.buttonStyle(.plain).accessibilityLabel(symbol)
                    .accessibilityAddTraits(draft.symbol == symbol ? .isSelected : [])
                }
            }.disabled(monitor != nil)
            HStack {
                Text(draft.keys.isEmpty ? "미지정" : draft.keys).font(.title3.monospaced())
                Spacer()
                Button(monitor == nil ? "단축키 입력" : "입력 취소") {
                    if monitor != nil { stop(); return }
                    note = "조합키와 일반 키 또는 F키를 누르세요. Esc로 취소합니다."
                    let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isSheet })
                    monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
                        guard event.window == window || event.window?.isSheet == true else { return event }
                        if event.keyCode == 53 { stop() }
                        else if !event.isARepeat && draft.record(event) { stop() }
                        return nil
                    }
                }
            }
            if let action = draft.action {
                Button("기본값 복원") {
                    if let original = MacBinding.defaults().first(where:{ $0.action == action }) {
                        let id = draft.id; draft = original; draft.id = id
                    }
                }.disabled(monitor != nil)
            }
            Text(duplicate ? "이미 사용 중인 이름 또는 단축키입니다." : note.isEmpty ? "macOS가 먼저 처리하는 조합은 녹화되지 않을 수 있습니다." : note)
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("저장") {
                    var values = store.items
                    var item = draft
                    item.name = name
                    item.id = UUID().uuidString
                    if let index = values.firstIndex(where:{ $0.id == draft.id }) { values[index] = item }
                    else { values.append(item) }
                    store.save(values)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
                .disabled(monitor != nil || name.isEmpty || name.count > 24 || draft.keys.isEmpty || duplicate)
            }
        }.padding(24).frame(width:410).onDisappear { stop() }
    }
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; note = ""
    }
}
