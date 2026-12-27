import SwiftUI
import UIKit

@main struct PulseDeckApp: App {
    @StateObject private var client = Client()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Deck().environmentObject(client)
                .onAppear { client.connect() }
                .onChange(of: phase) { _, p in
                    if p == .active { client.connect() }
                    if p == .background { client.stop() }
                }
        }
    }
}

struct Deck: View {
    @EnvironmentObject var client: Client
    @State var editing = false
    @State var pairing = false
    @State var monitor = false
    @AppStorage("deck.assignments") private var mappings = Data()
    private var assignments: [String:String] { (try? JSONDecoder().decode([String:String].self, from:mappings)) ?? [:] }
    private var catalog: [(String,String)] {
        (["일상","편집","AI"].flatMap { keys[$0] ?? [] }) + [("calculator","계산기")]
    }
    func assign(_ action: String, to slot: String) {
        var next = assignments
        next[profile + "/" + slot] = action
        if let data = try? JSONEncoder().encode(next) { mappings = data }
    }
    @AppStorage("deck.profile") var profile = "일상"
    @State private var page = ""
    @State private var draft: Int?
    @State private var dragging: String?
    let profiles = ["일상","플러그인","AI 모니터","프로세스","AI","편집","미디어","시스템"]
    let names = ["일상":"홈","AI":"개발","편집":"작업"]
    let mint = Color(red:0.12,green:0.92,blue:0.72)
    let panel = Color(red:0.084,green:0.106,blue:0.15)
    let providers = ["Codex","Claude","Gemini"]
    var current: String { page.isEmpty ? profile : page }
    var slots: [String] {
        let home = "terminal codex safari finder obsidian capture claude gemini monitor notes calendar calculator music settings spotlight"
        let layouts = ["일상":home,"미디어":"music playPause mute safari capture notes","시스템":"monitor settings terminal finder calculator spotlight nextWindow capture mute calendar"]
        return layouts[profile]?.split(separator:" ").map(String.init) ?? keys[profile]?.map(\.0) ?? []
    }
    func tint(_ id:String) -> Color {
        switch id {
        case "codex","monitor","playPause","save": return mint
        case "terminal","capture","copy": return .cyan
        case "claude","calculator","finder","paste": return .orange
        case "gemini","safari","nextWindow": return Color(red:0.47,green:0.63,blue:1)
        case "notes","spotlight": return .yellow
        case "calendar","music","mute": return .pink
        case "obsidian","undo","redo": return Color(red:0.77,green:0.59,blue:1)
        default: return .teal
        }
    }
    let keys = [
        "일상":[("finder","Finder"),("safari","Safari"),("notes","메모"),("calendar","캘린더"),("music","음악"),("capture","화면 캡처"),("settings","시스템 설정"),("mute","음소거")],
        "편집":[("copy","복사"),("paste","붙여넣기"),("undo","실행 취소"),("redo","다시 실행"),("save","저장"),("spotlight","Spotlight"),("nextWindow","앱 전환"),("playPause","재생 / 일시정지")],
        "AI":[("claude","Claude"),("gemini","Gemini"),("codex","Codex"),("terminal","터미널"),("obsidian","Obsidian"),("monitor","활성 상태 보기")]]
    private let icons = [
        "finder":"folder", "safari":"safari", "notes":"note.text", "calendar":"calendar",
        "music":"music.note", "capture":"camera.viewfinder", "settings":"gearshape", "mute":"speaker.slash",
        "copy":"doc.on.doc", "paste":"doc.on.clipboard", "undo":"arrow.uturn.backward", "redo":"arrow.uturn.forward",
        "save":"square.and.arrow.down", "spotlight":"magnifyingglass", "nextWindow":"macwindow.on.rectangle",
        "playPause":"playpause", "claude":"sun.max", "gemini":"sparkles", "codex":"terminal",
        "terminal":"chevron.left.forwardslash.chevron.right", "obsidian":"book.closed", "monitor":"waveform.path.ecg", "calculator":"number"
    ]

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width >= 850
            let narrow = g.size.width < 650
            VStack(spacing:16) {
                HStack(spacing:12) {
                    Image(systemName:"waveform").foregroundStyle(mint).font(.largeTitle)
                    if !narrow { Text("Pulse Deck").font(.system(size:30,weight:.heavy,design:.rounded)) }
                    Spacer()
                    Menu {
                        ForEach(client.hosts) { host in Button(host.name + " · " + host.ip) { client.select(host.id) } }
                        Button("Mac 연결 관리", systemImage:"lock.laptopcomputer") { pairing = true }
                    } label: {
                        HStack {
                            Circle().fill(client.online ? mint : .orange).frame(width:9,height:9)
                            Text(client.state?.mac ?? "Mac 선택").lineLimit(1)
                            Image(systemName:"chevron.down").font(.caption)
                        }.padding(.horizontal).frame(height:46).background(panel,in:.rect(cornerRadius:13))
                    }
                    if page.isEmpty {
                        Button { editing.toggle(); dragging = nil } label: {
                            Label(editing ? "완료":"편집",systemImage:editing ? "checkmark":"pencil")
                                .fixedSize().padding(.horizontal).frame(height:46)
                                .background(editing ? mint.opacity(0.2):panel,in:.rect(cornerRadius:13))
                        }.foregroundStyle(editing ? mint:.white)
                    }
                }.font(.headline)
                Divider()
                HStack {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack {
                            ForEach(profiles,id:\.self) { item in
                                Button(names[item] ?? item) {
                                    editing = false; dragging = nil
                                    if item == "플러그인" || item == "AI 모니터" || item == "프로세스" { page = item }
                                    else { profile = item; page = "" }
                                }.font(.headline).padding(.horizontal,16).frame(height:46)
                                .foregroundStyle(current == item ? mint:.white.opacity(0.68))
                                .background(mint.opacity(current == item ? 0.14:0),in:.rect(cornerRadius:13))
                            }
                        }
                    }
                    if wide { Text(editing ? "탭으로 변경 · 드래그로 교환" : client.status).font(.subheadline).foregroundStyle(.secondary).fixedSize() }
                }
                if !wide { Text(editing ? "탭으로 변경 · 드래그로 교환" : client.status).font(.caption) }
                if page != "AI 모니터" && page != "프로세스" {
                    HStack(spacing:12) {
                        ForEach(providers,id:\.self) { name in
                            Button { editing = false; page = "AI 모니터" } label: { summary(name,narrow) }
                        }
                    }
                }
                HStack(alignment:.top,spacing:18) {
                    GeometryReader { area in
                        let count = narrow ? 3 : 5
                        let height = min(240,max(100,(area.size.height-32)/3))
                        if page == "프로세스" { ProcessList() } else { ScrollView {
                            if page == "AI 모니터" {
                                VStack(spacing:16) { Monitor(state:client.state) }
                            } else if page == "플러그인" && (client.state?.plugins ?? []).isEmpty {
                                ContentUnavailableView("연결된 플러그인이 없습니다",systemImage:"puzzlepiece.extension")
                            } else {
                                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:count),spacing:14) {
                                    if page == "플러그인" {
                                        ForEach(client.state?.plugins ?? []) { item in
                                            Pad(title:item.title ?? item.id,image:item.image,color:mint) { down in
                                                client.send("plugin",id:item.id,down:down)
                                            }.frame(height:height).disabled(!client.online || item.online == false).opacity(item.online == false ? 0.4:1)
                                        }
                                    } else {
                                        ForEach(slots,id:\.self) { id in configuredKey((id,id)).frame(height:height) }
                                    }
                                }.padding(.vertical,2)
                            }
                        }.id(current) }
                    }
                    if wide { systemPanel.frame(width:min(238,g.size.width * 0.19)) }
                }
                if !wide {
                    HStack {
                        if !narrow { Text("CPU \(percent(client.state?.cpu))   RAM \(percent(client.state?.ram))") }
                        VolumeDial(value:client.state?.volume) { client.send("volume",value:$0) }
                        Spacer()
                        muteButton
                    }.disabled(!client.online || editing)
                }
            }.padding(narrow ? 12:26)
        }
        .background(LinearGradient(colors:[Color(red:0.08,green:0.14,blue:0.19),Color(red:0.04,green:0.05,blue:0.075)],startPoint:.topLeading,endPoint:.center).ignoresSafeArea())
        .preferredColorScheme(.dark).buttonStyle(.plain).tint(mint)
            .sheet(isPresented:$pairing) { PairSheet().environmentObject(client) }
            .alert("실행 결과", isPresented:Binding(get:{ client.actionError != nil },set:{ if !$0 { client.actionError = nil } })) {
                Button("확인") { client.actionError = nil }
            } message: { Text(client.actionError ?? "") }
            .onAppear { if client.hosts.isEmpty { pairing = true } }

        .preferredColorScheme(.dark)
    }
    func summary(_ name:String,_ narrow:Bool) -> some View {
        let id = name.lowercased()
        let u = client.state?.usage?.first { $0.id.lowercased() == id }
        let q = client.state?.quota?[id]?.windows?.first
        return VStack(spacing:7) {
            HStack {
                if !narrow { Image(systemName:icons[id]!).foregroundStyle(tint(id)) }
                Text(name).font(.headline)
                if !narrow {
                    Spacer()
                    Text(u?.input == nil && u?.output == nil ? "— 토큰" : "\(((u?.input ?? 0)+(u?.output ?? 0)).formatted()) 토큰")
                        .font(.system(.subheadline,design:.monospaced)).foregroundStyle(.secondary)
                }
            }.lineLimit(1).minimumScaleFactor(0.7)
            if let q { ProgressView(value:q.remaining,total:100).tint(tint(id)).accessibilityLabel("남은 한도") }
        }.padding(.horizontal,12).frame(maxWidth:.infinity).frame(height:58).background(panel,in:.rect(cornerRadius:14))
    }
    func ring(_ label:String,_ value:Int?,_ color:Color) -> some View {
        VStack {
            ZStack {
                Circle().stroke(.white.opacity(0.1),lineWidth:6)
                Circle().trim(from:0,to:CGFloat(value ?? 0)/100).stroke(color,style:StrokeStyle(lineWidth:6,lineCap:.round)).rotationEffect(.degrees(-90))
                Text(percent(value)).font(.headline.monospacedDigit())
            }.aspectRatio(1,contentMode:.fit)
            Text(label).font(.caption.bold()).foregroundStyle(.secondary)
        }
    }
    var muteButton: some View {
        Button { client.send("mute") } label: {
            Label("음소거",systemImage:"speaker.slash").font(.headline).frame(maxWidth:.infinity,minHeight:48).background(.white.opacity(0.06),in:.rect(cornerRadius:12))
        }
    }
    var systemPanel: some View {
        VStack(spacing:16) {
            HStack(spacing:16) {
                ring("CPU",client.state?.cpu,mint)
                ring("RAM",client.state?.ram,.orange)
            }
            Divider()
            Text("음량").foregroundStyle(.secondary)
            Text(percent(draft ?? client.state?.volume)).font(.title.bold().monospacedDigit())
            GeometryReader { g in
                let h = max(1,g.size.height-26)
                let fill = h * CGFloat(draft ?? client.state?.volume ?? 0)/100
                ZStack(alignment:.bottom) {
                    Capsule().fill(.white.opacity(0.14)).frame(width:12,height:h)
                    Capsule().fill(mint).frame(width:12,height:fill)
                    Circle().fill(mint).frame(width:26,height:26).offset(y:13-fill)
                }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { v in
                    draft = Int(max(0,min(100,100*(1-(v.location.y-13)/h))).rounded())
                }.onEnded { _ in if let draft { client.send("volume",value:draft) }; draft = nil })
                .accessibilityElement().accessibilityLabel("음량").accessibilityValue(percent(client.state?.volume))
                .accessibilityAdjustableAction { dir in client.send("volume",value:min(100,max(0,(client.state?.volume ?? 0)+(dir == .increment ? 5 : -5)))) }
            }
            muteButton
        }.padding(18).background(panel,in:.rect(cornerRadius:22)).disabled(!client.online || editing)

    }
    private func configuredKey(_ key: (String, String)) -> some View {
        let action = assignments[profile + "/" + key.0] ?? key.0
        let plugin = client.state?.plugins?.first { $0.id == action }
        let builtin = catalog.first { $0.0 == action }
        let title = plugin?.title ?? builtin?.1 ?? "연결 안 됨"
        let pad = Pad(title: title, image: plugin?.image, color: tint(action), symbol: icons[action] ?? "puzzlepiece.extension") { down in
            guard !editing else { return }
            if let plugin, plugin.online != false {
                client.send("plugin", id: plugin.id, down: down)
            } else if builtin != nil && down {
                client.send(action)
            }
        }
        .id(action)
        .disabled(editing || !client.online || plugin?.online == false)
        return Group {
            if editing {
                Menu {
                    ForEach(catalog, id: \.0) { option in
                        Button(option.1) { assign(option.0, to: key.0) }
                    }
                    Section("플러그인") {
                        ForEach(client.state?.plugins ?? []) { item in
                            Button(item.title ?? item.id) { assign(item.id, to: key.0) }
                        }
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        pad.allowsHitTesting(false)
                        Image(systemName: "pencil.circle.fill").font(.title2).foregroundStyle(mint).padding(12)
                    }
                }.accessibilityLabel("동작 변경 " + title)
                .onDrag { dragging = key.0; return NSItemProvider(object:key.0 as NSString) }
                .dropDestination(for:String.self) { items,_ in
                    guard let from = dragging, items.first == from, slots.contains(from), from != key.0 else { return false }
                    var next = assignments
                    let path = profile + "/"
                    next[path + key.0] = next[path + from] ?? from
                    next[path + from] = action
                    if let data = try? JSONEncoder().encode(next) { mappings = data }
                    dragging = nil
                    return true
                }
            } else { pad }
        }
    }
    func percent(_ v: Int?) -> String { v.map { "\($0)%" } ?? "—" }
}

struct Pad: View {
    let title: String
    let image: String?
    let color: Color
    var symbol: String = "puzzlepiece.extension"
    let edge: (Bool) -> Void
    @GestureState private var pressed = false
    @State private var sent = false
    func release() { if sent { sent = false; edge(false) } }
    var body: some View {
        VStack(spacing:14) {
            if let image, image.hasPrefix("data:image/"), let tail = image.split(separator:",",maxSplits:1).last,
               let data = Data(base64Encoded:String(tail)), let bitmap = UIImage(data:data) {
                Image(uiImage:bitmap).resizable().scaledToFit().frame(height:38)
            } else {
                Image(systemName: symbol).font(.system(size: 44, weight: .medium)).foregroundStyle(color)
            }
            Text(title).font(.title3.bold()).lineLimit(2).minimumScaleFactor(0.65).multilineTextAlignment(.center)
        }.padding(6).frame(maxWidth:.infinity,maxHeight:.infinity)
         .background(LinearGradient(colors:[Color(red:0.14,green:0.18,blue:0.24),Color(red:0.085,green:0.11,blue:0.16)],startPoint:.top,endPoint:.bottom),in:.rect(cornerRadius:21))
        .overlay(RoundedRectangle(cornerRadius:21).stroke(pressed ? Color.mint:.white.opacity(0.10),lineWidth:pressed ? 3:1))
        .scaleEffect(pressed ? 0.95:1).animation(.easeOut(duration:0.1),value:pressed)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0).updating($pressed) { _, p, _ in p = true }
            .onChanged { _ in if !sent { sent = true; UIImpactFeedbackGenerator(style:.light).impactOccurred(); edge(true) } }.onEnded { _ in release() })
        .onChange(of:pressed) { _, down in if !down { release() } }.onDisappear { release() }
        .accessibilityAddTraits(.isButton).accessibilityAction { edge(true); edge(false) }
    }
}
struct VolumeDial: View {
    let value: Int?
    let change: (Int) -> Void
    @State private var draft: Int?
    var shown: Int { draft ?? value ?? 0 }
    var body: some View {
        HStack {
            Text("음량").font(.caption)
            ZStack {
                Circle().stroke(.gray.opacity(0.3),lineWidth:6)
                Circle().trim(from:0,to:CGFloat(shown)/100).stroke(.cyan,style:StrokeStyle(lineWidth:6,lineCap:.round)).rotationEffect(.degrees(-90))
                Text(draft == nil && value == nil ? "—" : "\(shown)").monospacedDigit()
            }.frame(width:64,height:64).contentShape(Circle())
            .gesture(DragGesture(minimumDistance:0).onChanged { touch in
                let p = touch.location
                var angle = atan2(p.x - 32, 32 - p.y)
                if angle < 0 { angle += 2 * .pi }
                draft = Int((angle / (2 * .pi) * 100).rounded())
            }.onEnded { _ in if let draft { change(draft) }; draft = nil })
            .accessibilityLabel("음량").accessibilityValue("\(shown)%")
            .accessibilityAdjustableAction { dir in change(min(100,max(0,shown + (dir == .increment ? 5 : -5)))) }
        }
    }
}
struct Monitor: View {
    @State private var detail: DetailTarget?
    @State private var expanded = Set<String>()
    let state: DeckState?
    var body: some View {
        if let state {
            ForEach(["codex","claude","gemini"],id:\.self) { provider in
                let usage = state.usage?.first { $0.id.lowercased() == provider }
                let quota = state.quota?[provider]
                VStack(alignment:.leading,spacing:5) {
                    Label(provider.capitalized,systemImage:provider == "codex" ? "terminal" : provider == "claude" ? "sun.max" : "sparkles").font(.title2.bold()).foregroundStyle(provider == "codex" ? Color.mint : provider == "claude" ? .orange : Color(red:0.47,green:0.63,blue:1))
                    Text("오늘 입력 \(usage?.input?.formatted() ?? "—")  ·  출력 \(usage?.output?.formatted() ?? "—")")
                    ForEach(Array((quota?.windows ?? []).enumerated()),id:\.offset) { _, w in
                        ProgressView(value:w.remaining,total:100) { Text("\(w.label) · \(w.remaining.formatted(.number.precision(.fractionLength(0...2))))% 남음") }
                        if let t = w.reset { Text("초기화 \(Date(timeIntervalSince1970:t).formatted())").font(.caption) }
                    }
                    if let note = quota?.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                    if let agents = usage?.agents, !agents.isEmpty {
                        let live = agents.filter { ["active","running","waiting"].contains($0.status ?? "") }
                        Button {
                            if expanded.contains(provider) { expanded.remove(provider) } else { expanded.insert(provider) }
                        } label: {
                            HStack {
                                Text("실행 중 \(live.filter { $0.status != "waiting" }.count)개")
                                Text("전체 \(agents.count)개").foregroundStyle(.secondary)
                                Image(systemName:expanded.contains(provider) ? "chevron.up":"chevron.down")
                            }.font(.subheadline.bold()).frame(minHeight:32)
                        }
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:210),spacing:10)],spacing:10) {
                            ForEach(Array((expanded.contains(provider) ? agents : live).enumerated()),id:\.offset) { _, a in
                                let active = ["active","running"].contains(a.status ?? "")
                                Button { detail = DetailTarget(provider:provider, agent:a) } label: { HStack {
                                    Circle().fill(active ? Color.mint:.gray).frame(width:8,height:8)
                                    Text(a.name ?? "에이전트").font(.subheadline)
                                    Spacer()
                                    Text(active ? "실행 중" : ["idle":"유휴","waiting":"입력 대기","ended":"종료","open":"열림"][a.status ?? ""] ?? "미확인")
                                        .font(.caption.bold()).foregroundStyle(active ? Color.mint:.secondary)
                                Image(systemName:"chevron.right").font(.caption2)
                                }.padding(12).background(Color.white.opacity(0.05),in:.rect(cornerRadius:10)) }
                            }
                        }
                    }
                    if usage?.agents?.isEmpty == true { Text("감지된 에이전트 없음").font(.subheadline).foregroundStyle(.secondary) }
                    if let note = usage?.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }.padding().frame(maxWidth:.infinity,alignment:.leading).background(Color(red:0.084,green:0.106,blue:0.15),in:RoundedRectangle(cornerRadius:18))
            }
            .sheet(item:$detail) { TaskDetail(target:$0) }
        } else { Text("Mac에 연결하면 사용량을 볼 수 있습니다.") }
    }
}

private struct DetailTarget: Identifiable {
    let id = UUID()
    var provider: String = ""
    var agent: DeckState.Usage.Agent?
    var process: MacProcess?
}

private struct ProcessList: View {
    @EnvironmentObject var client: Client
    @State private var query = ""
    @State private var memory = false
    @State private var manageable = false
    @State private var detail: DetailTarget?
    private var rows: [MacProcess] {
        let all = (client.processes ?? []).filter { (!manageable || $0.allowed) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || String($0.pid).contains(query)) }
        return memory ? all.sorted { $0.memory > $1.memory } : all
    }
    var body: some View {
        VStack(spacing:12) {
            HStack {
                TextField("이름 또는 PID 검색",text:$query).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                Picker("정렬",selection:$memory) {
                    Text("CPU").tag(false)
                    Text("메모리").tag(true)
                }.pickerStyle(.segmented).frame(width:150)
            }
            HStack {
                Text("Mac 사용자 프로세스 \(rows.count)개")
                Spacer()
                Button { manageable.toggle() } label: {
                    Label("종료 가능",systemImage:manageable ? "checkmark.circle.fill":"circle").foregroundStyle(manageable ? Color.mint:.secondary)
                }
                Button("새로고침",systemImage:"arrow.clockwise") { client.send("processList") }
            }.font(.subheadline)
            if client.processes == nil {
                Text(client.online ? "프로세스 조회 중…" : "Mac에 연결해 주세요.")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing:7) {
                        ForEach(rows) { item in
                            Button { detail = DetailTarget(process:item) } label: {
                                HStack {
                                    Image(systemName:item.allowed ? "app" : "lock").foregroundStyle(item.allowed ? Color.mint:.secondary).frame(width:24)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(item.name).lineLimit(1).font(.headline)
                                        Text("\(item.kind) · PID \(String(item.pid))").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(item.load).foregroundStyle(.mint)
                                    Text(item.ram).frame(width:110,alignment:.trailing)
                                    Image(systemName:"chevron.right").font(.caption)
                                }.monospacedDigit().padding(14).background(.white.opacity(0.06),in:.rect(cornerRadius:14))
                            }
                        }
                    }
                }
            }
        }.sheet(item:$detail) { TaskDetail(target:$0) }
        .task(id:client.online) {
            while client.online && !Task.isCancelled {
                if detail == nil { client.send("processList") }
                try? await Task.sleep(nanoseconds:5_000_000_000)
            }
        }
    }
}

private struct TaskDetail: View {
    @EnvironmentObject var client: Client
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var pending = false
    @State private var selected: MacProcess?
    let target: DetailTarget
    private var agent: DeckState.Usage.Agent? {
        guard let original = target.agent, let link = original.link else { return target.agent }
        return client.state?.usage?.first(where:{$0.id.lowercased()==target.provider})?.agents?.first(where:{$0.link==link})
    }
    private var process: MacProcess? {
        if let original = target.process { return client.processes?.first { $0.id == original.id } }
        guard let key = agent?.link else { return nil }
        let matches = (client.processes ?? []).filter { $0.links.contains(key) }
        return matches.count == 1 ? matches.first : nil
    }
    var body: some View {
        NavigationStack {
            List {
                if let a = agent {
                    Section(target.provider.capitalized) {
                        LabeledContent("세션",value:a.name ?? "—")
                        LabeledContent("상태",value:["active":"실행 중","idle":"유휴","ended":"종료","waiting":"입력 대기","open":"열림"][a.status ?? ""] ?? "미확인")
                        if let t = a.updated { LabeledContent("최근 기록",value:Date(timeIntervalSince1970:t).formatted()) }
                        if let i = a.input { LabeledContent("오늘 입력 토큰",value:i.formatted()) }
                        if let o = a.output { LabeledContent("오늘 출력 토큰",value:o.formatted()) }
                    }
                }
                if let p = process {
                    Section("Mac 프로세스") {
                        LabeledContent("이름",value:p.name)
                        LabeledContent("PID / 부모 PID",value:"\(String(p.pid)) / \(String(p.parent))")
                        LabeledContent("시작 시각",value:p.started)
                        LabeledContent("CPU",value:p.load)
                        LabeledContent("메모리",value:p.ram)
                        LabeledContent("유형",value:p.kind)
                        if !p.links.isEmpty { LabeledContent("연결된 세션",value:String(p.links.count)) }
                    }
                    if p.allowed && (target.agent == nil || (p.links.count == 1 && agent?.status != "ended")) {
                        Button(role:.destructive) {
                            selected = p; confirm = true
                        } label: { Label(pending ? "종료 확인 중…" : (target.agent == nil ? "프로세스 종료":"세션 종료"),systemImage:"stop.circle") }
                        .disabled(pending || !client.online)
                    } else {
                        Text(p.links.count > 1 ? "여러 세션이 공유하는 프로세스입니다. 개별 작업은 원래 앱에서 중지하세요." : "보호된 프로세스 또는 종료된 세션입니다.").foregroundStyle(.secondary)
                    }
                } else if client.processes == nil {
                    Text("Mac 프로세스 확인 중…")
                } else {
                    Text(target.agent == nil ? "프로세스가 종료되었거나 상태가 변경됐습니다." : "이 세션에만 연결된 실행 프로세스를 확인할 수 없습니다.").foregroundStyle(.secondary)
                }
            }.navigationTitle(target.agent == nil ? "프로세스 상세":"세션 상세").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("닫기") { dismiss() } }
            .confirmationDialog("종료하시겠습니까?",isPresented:$confirm,titleVisibility:.visible) {
                Button("종료",role:.destructive) {
                    guard let p = selected, p.id == process?.id, client.online else { return }
                    pending = true
                    client.send("stopProcess",id:p.id)
                }
                Button("취소",role:.cancel) {}
            } message: { Text("\(selected?.name ?? "") · PID \(String(selected?.pid ?? 0))\n저장하지 않은 내용과 해당 프로세스의 작업이 사라질 수 있습니다.") }
        }.onChange(of:client.stopped) { _,id in if pending && id == selected?.id { dismiss() } }
        .onChange(of:client.actionError) { _,error in if error != nil { dismiss() } }
        .onChange(of:client.online) { _,online in if !online { dismiss() } }
        .task {
            while !Task.isCancelled && client.online {
                if !pending { client.send("processList") }
                try? await Task.sleep(nanoseconds:4_000_000_000)
            }
        }
    }
}
