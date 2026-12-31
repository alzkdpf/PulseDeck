import SwiftUI
import UIKit
import Charts

@main struct PulseDeckApp: App {
    @StateObject private var client = Client()
    @Environment(\.scenePhase) private var phase
    @AppStorage("deck.keepScreenAwake") private var keepScreenAwake = true
    var body: some Scene {
        WindowGroup {
            Deck(keepScreenAwake: $keepScreenAwake).environmentObject(client)
                .onChange(of: phase, initial: true) { _, p in
                    UIApplication.shared.isIdleTimerDisabled = keepScreenAwake && p == .active
                    if p == .active && !client.online { client.connect() }
                    if p == .background { client.stop() }
                }
                .onChange(of: keepScreenAwake) { _, enabled in
                    UIApplication.shared.isIdleTimerDisabled = enabled && phase == .active
                }
        }
    }
}

struct Deck: View {
    @EnvironmentObject var client: Client
    @Binding var keepScreenAwake: Bool
    @State var editing = false
    @State var pairing = false
    @State var monitor = false
    @AppStorage("deck.assignments") private var mappings = Data()
    private var assignments: [String:String] { (try? JSONDecoder().decode([String:String].self, from:mappings)) ?? [:] }
    private var catalog: [(String,String)] {
        (["일상","편집","AI"].flatMap { keys[$0] ?? [] }) + [("calculator","계산기")]
    }
    @State private var editingKey: KeyTarget?
    @AppStorage("deck.keys.v2") private var keysData = Data()
    private var stored: [String:KeySpec] { (try? JSONDecoder().decode([String:KeySpec].self,from:keysData)) ?? [:] }
    private var prefix: String { client.selected+"/"+profile+"/" }
    private func configuration(_ slot:String) -> KeySpec {
        let original = slot.hasPrefix("extra-") ? "" : slot
        return stored[prefix+slot] ?? KeySpec(action:assignments[profile+"/"+slot] ?? original)
    }
    private func writeKeys(_ changes:[String:KeySpec]) {
        guard !client.selected.isEmpty else { return }
        var next = stored
        for (slot,item) in changes { next[prefix+slot] = item }
        if let data = try? JSONEncoder().encode(next) { keysData = data }
    }
    private var extras: Int {
        Int(stored[prefix+"#count"]?.action ?? "") ?? 0
    }
    @AppStorage("deck.home.density") private var density = ShortcutDensity.medium
    @AppStorage("deck.profile") var profile = "일상"
    @State private var page = CommandLine.arguments.contains("--monitor") ? "AI 모니터" : ""
    @State private var dragging: String?
    let profiles = ["일상","플러그인","AI 모니터","프로세스","AI","편집","시스템"]
    let names = ["일상":"홈","AI":"개발","편집":"작업"]
    let mint = Color(red:0.12,green:0.92,blue:0.72)
    let panel = Color(red:0.084,green:0.106,blue:0.15)
    let providers = ["Codex","Claude","Gemini"]
    var current: String { page.isEmpty ? profile : page }
    private var home: Bool { current == "일상" }
    private let macKeys = [
        ("spotlight", "Spotlight", "magnifyingglass"),
        ("switchApp", "앱 전환", "macwindow.on.rectangle"),
        ("showDesktop", "데스크탑 보기", "desktopcomputer"),
        ("hideApps", "모든 창 숨기기", "eye.slash"),
        ("restoreApps", "숨긴 앱 복원", "arrow.uturn.backward"),
        ("lockScreen", "Mac 화면 잠금", "lock")
    ]

    private func selectTab(_ item: String) {
        editing = false
        dragging = nil
        if ["플러그인", "AI 모니터", "프로세스"].contains(item) {
            page = item
        } else {
            profile = item
            page = ""
        }
    }

    private func swipeTab(_ drag: DragGesture.Value, allowPlugin: Bool = false) {
        guard !editing, !pairing, (page != "플러그인" || allowPlugin),
              let direction = tabSwipeDirection(horizontal: drag.translation.width, vertical: drag.translation.height,
                                                projected: drag.predictedEndTranslation.width),
              let index = profiles.firstIndex(of:current) else { return }
        let next = index + direction
        if profiles.indices.contains(next) {
            withAnimation(.easeInOut(duration:0.18)) { selectTab(profiles[next]) }
        }
    }
    var slots: [String] {
        let home = "terminal codex safari finder obsidian capture claude gemini monitor notes calendar calculator music settings spotlight"
        let layouts = ["일상":home,"시스템":"monitor settings terminal finder calculator spotlight nextWindow capture mute calendar"]
        let base = layouts[profile]?.split(separator:" ").map(String.init) ?? keys[profile]?.map(\.0) ?? []
        return base + (0..<extras).map { "extra-"+String($0) }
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
                    Toggle(isOn:$keepScreenAwake) {
                        if narrow { Image(systemName:"sun.max") }
                        else { Text("iPad 화면 켜두기") }
                    }
                    .fixedSize().accessibilityLabel("iPad 화면 켜두기")
                    Menu {
                        ForEach(client.hosts) { host in Button(host.name + " · " + (host.ip == Pairing.usbHost ? "USB" : host.ip)) { client.select(host.id) } }
                        Button("Mac 연결 관리", systemImage:"lock.laptopcomputer") { pairing = true }
                    } label: {
                        HStack {
                            Circle().fill(client.online ? mint : .orange).frame(width:9,height:9)
                            Text(client.state?.mac ?? "Mac 선택").lineLimit(1)
                            Image(systemName:"chevron.down").font(.caption)
                        }.padding(.horizontal).frame(height:46).background(panel,in:.rect(cornerRadius:13))
                    }
                    if page.isEmpty {
                        if editing {
                            Button {
                                editingKey = KeyTarget(id:"extra-"+String(extras),host:client.selected,initial:KeySpec(action:""))
                            } label: {
                                Image(systemName:"plus.square").font(.title2).frame(width:44,height:44)
                            }.accessibilityLabel("키 추가")
                        }
                        Button { editing.toggle(); dragging = nil } label: {
                            Label(editing ? "완료":"편집",systemImage:editing ? "checkmark":"pencil")
                                .fixedSize().padding(.horizontal).frame(height:46)
                                .background(editing ? mint.opacity(0.2):panel,in:.rect(cornerRadius:13))
                        }.foregroundStyle(editing ? mint:.white)
                    }
                }.font(.headline).contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance:22).onEnded { swipeTab($0, allowPlugin:true) })
                Divider()
                HStack {
                    ScrollViewReader { tabStrip in
                        ScrollView(.horizontal,showsIndicators:false) {
                            HStack {
                                ForEach(profiles,id:\.self) { item in
                                    Button(names[item] ?? item) { selectTab(item) }
                                        .font(.headline).padding(.horizontal,16).frame(height:46)
                                        .foregroundStyle(current == item ? mint:.white.opacity(0.68))
                                        .background(mint.opacity(current == item ? 0.14:0),in:.rect(cornerRadius:13))
                                        .accessibilityAddTraits(current == item ? .isSelected : [])
                                        .id(item)
                                }
                            }
                        }
                        .onChange(of:current,initial:true) { _, selected in
                            withAnimation(.easeOut(duration:0.18)) { tabStrip.scrollTo(selected, anchor:.center) }
                        }
                    }
                    if wide { Text(editing ? "탭으로 변경 · 드래그로 교환" : client.status).font(.subheadline).foregroundStyle(.secondary).fixedSize() }
                }
                if !wide { Text(editing ? "탭으로 변경 · 드래그로 교환" : client.status).font(.caption) }
                if !home && page != "AI 모니터" && page != "프로세스" {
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
                        if page == "프로세스" { ProcessList() }
                        else if page == "AI 모니터" { Monitor(state:client.state,width:area.size.width) }
                        else { ScrollView {
                            if home {
                                homeSections(width:area.size.width)
                            } else if page == "플러그인" && (client.state?.plugins ?? []).isEmpty {
                                ContentUnavailableView("연결된 플러그인이 없습니다",systemImage:"puzzlepiece.extension")
                            } else {
                                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:14),count:count),spacing:14) {
                                    if page == "플러그인" {
                                        ForEach(client.state?.plugins ?? []) { item in
                                            Pad(title:item.title ?? item.id,image:item.image,color:mint,momentary:true) { down in
                                                client.send("plugin",id:item.id,down:down)
                                            }.frame(height:height).disabled(!client.online || item.online == false).opacity(item.online == false ? 0.4:1)
                                        }
                                    } else {
                                        ForEach(slots,id:\.self) { id in configuredKey((id,id)).frame(height:height) }
                                    }
                                }.padding(.vertical,2)
                            }
                        }.id(current) }
                    }.simultaneousGesture(DragGesture(minimumDistance:22).onEnded { swipeTab($0) })
                    if wide && page != "AI 모니터" { systemPanel.frame(width:min(238,g.size.width * 0.19)) }
                }
                if !wide && page != "AI 모니터" {
                    HStack {
                        if !narrow { Text("CPU \(percent(client.state?.cpu))   RAM \(percent(client.state?.ram))") }
                        VolumeDial(value:client.state?.volume) { client.send("volume",value:$0) }
                            .frame(width:74,height:74)
                        Spacer(minLength:0)
                        mediaControls.frame(maxWidth:200)
                        Spacer(minLength:0)
                        muteButton.labelStyle(.iconOnly).frame(width:46)
                    }.disabled(!client.online || editing)
                }
            }.padding(narrow ? 12:26)
        }
        .background(LinearGradient(colors:[Color(red:0.08,green:0.14,blue:0.19),Color(red:0.04,green:0.05,blue:0.075)],startPoint:.topLeading,endPoint:.center).ignoresSafeArea())
        .preferredColorScheme(.dark).buttonStyle(.plain).tint(mint)
            .onAppear { if profile == "미디어" { profile = "일상" } }
            .onChange(of:client.online,initial:true) { _,online in
                if online { client.send("listApps") }
            }
            .onChange(of:client.selected) { _,_ in editingKey = nil; dragging = nil; editing = false }
            .sheet(item:$editingKey) { target in
                KeyEditor(initial:target.initial,catalog:catalog) { value in
                    guard target.host == client.selected else { return }
                    if target.id == "extra-"+String(extras) {
                        if !value.action.isEmpty { writeKeys([target.id:value,"#count":KeySpec(action:String(extras+1))]) }
                    } else if extras>0 && target.id == "extra-"+String(extras-1) && value.action.isEmpty {
                        writeKeys([target.id:value,"#count":KeySpec(action:String(extras-1))])
                    } else { writeKeys([target.id:value]) }
                }
            }
            .sheet(isPresented:$pairing) { PairSheet().environmentObject(client) }
            .alert("실행 결과", isPresented:Binding(get:{ client.actionError != nil },set:{ if !$0 { client.actionError = nil } })) {
                Button("확인") { client.actionError = nil }
            } message: { Text(client.actionError ?? "") }
            .onAppear { if client.hosts.isEmpty { pairing = true } }

        .preferredColorScheme(.dark)
    }
    private func homeSections(width: CGFloat) -> some View {
        VStack(alignment:.leading,spacing:14) {
            networkPanel(wide:width >= 620)
            let sections = width >= 680 ? AnyLayout(HStackLayout(alignment:.top,spacing:14)) : AnyLayout(VStackLayout(spacing:14))
            sections {
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        Text("Mac 제어").font(.headline)
                        Spacer()
                        Button { client.checkMacControls() } label: {
                            if client.checkingMacControls {
                                HStack(spacing:6) {
                                    ProgressView().controlSize(.small)
                                    Text("진단 중").font(.caption)
                                }
                            } else {
                                Label("권한 진단",systemImage:"stethoscope").font(.caption)
                            }
                        }.foregroundStyle(mint).disabled(editing || client.checkingMacControls)
                    }
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:8) {
                        ForEach(macKeys,id:\.0) { action,title,symbol in
                            macControl(action, title:title, symbol:symbol,
                                       binding:client.state?.macKeys?.first { $0.action == action })
                        }
                        ForEach((client.state?.macKeys ?? []).filter { $0.action == nil }) { binding in
                            macControl("macShortcut", title:binding.name, symbol:"keyboard", binding:binding)
                        }
                    }.disabled(editing || !client.online)
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(panel,in:.rect(cornerRadius:18))
                VStack(alignment:.leading,spacing:12) {
                    HStack(spacing:6) {
                        Text("내 단축키").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength:0)
                        HStack(spacing:0) {
                            ForEach(ShortcutDensity.allCases,id:\.self) { option in
                                Button { density = option } label: {
                                    Text(option.title).font(.system(size:14,weight:.semibold))
                                        .foregroundStyle(density == option ? mint : .secondary)
                                        .frame(width:54,height:34)
                                        .background(density == option ? mint.opacity(0.16) : .clear,in:.rect(cornerRadius:8))
                                }
                                .accessibilityIdentifier("density." + option.rawValue)
                                .accessibilityAddTraits(density == option ? .isSelected : [])
                                .accessibilityHint("\(option.columns)열")
                            }
                        }.padding(3).background(.black.opacity(0.28),in:.rect(cornerRadius:11))
                    }
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:density.gap),count:density.columns),spacing:density.gap) {
                        ForEach(slots,id:\.self) { id in
                            configuredKey((id,id),density:density).frame(height:density.height)
                                .accessibilityIdentifier("shortcut." + id)
                        }
                    }
                }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(panel,in:.rect(cornerRadius:18))
            }
        }.padding(.vertical,2)
    }

    private func macControl(_ action: String, title: String, symbol: String, binding: DeckState.MacKey?) -> some View {
        func trigger() {
            if let binding { client.send("macShortcut", id:binding.id) }
            else { client.send(action) }
        }
        let label = VStack(spacing:3) {
            Image(systemName:binding?.icon ?? symbol).font(.title2).foregroundStyle(action == "lockScreen" ? .orange : mint)
            Text(title).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
            if let binding {
                Text(binding.keys).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.horizontal,6).padding(.vertical,2).background(.black.opacity(0.25),in:.rect(cornerRadius:5))
            } else if action == "hideApps" || action == "restoreApps" {
                Text("시스템 제어").font(.caption2).foregroundStyle(.secondary)
            }
            if action == "lockScreen" { Text("길게 누르기").font(.caption2).foregroundStyle(.secondary) }
        }.padding(5).frame(maxWidth:.infinity).frame(height:104)
            .background(.white.opacity(0.05),in:.rect(cornerRadius:12)).contentShape(Rectangle())
        return Group {
            if action == "lockScreen" {
                label.onLongPressGesture(minimumDuration:0.7) { trigger() }
                    .accessibilityElement(children:.combine).accessibilityAddTraits(.isButton)
                    .accessibilityAction(named:Text("Mac 잠그기")) { trigger() }
            } else {
                Button { trigger() } label: { label }
                    .accessibilityIdentifier("macControl." + title)
            }
        }
    }

    private func networkPanel(wide: Bool) -> some View {
        let usb = client.preferUSB || client.hosts.first(where: { $0.id == client.selected })?.ip == Pairing.usbHost
        let end = client.networkHistory.last?.id ?? Date()
        let layout = wide ? AnyLayout(HStackLayout(spacing:18)) : AnyLayout(VStackLayout(spacing:12))
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("네트워크 상태").font(.headline)
                Spacer()
                Label(client.online ? (usb ? "USB 연결됨" : "LAN 연결됨") : client.status,
                      systemImage:usb ? "cable.connector" : "network")
                    .font(.caption).foregroundStyle(client.online ? mint : .secondary)
            }
            if let network = client.state?.networkAdapters {
                let activeLabel = network.adapters.first { $0.id == client.activeAdapter }?.label
                let selection = client.selectedAdapter == nil
                    ? activeLabel.map { "자동 · \($0)" } ?? "자동"
                    : activeLabel ?? client.selectedAdapter ?? "자동"
                Menu {
                    Button {
                        client.selectAdapter(nil)
                    } label: {
                        Label("자동",systemImage:client.selectedAdapter == nil ? "checkmark" : "network")
                    }
                    ForEach(network.adapters) { adapter in
                        Button {
                            client.selectAdapter(adapter.id)
                        } label: {
                            Label(adapter.label,systemImage:client.selectedAdapter == adapter.id ? "checkmark" : "network")
                        }
                    }
                } label: {
                    Label(selection,
                          systemImage:"chevron.up.chevron.down").font(.caption)
                        .padding(.horizontal,9).padding(.vertical,6).background(.white.opacity(0.07),in:.capsule)
                }.accessibilityLabel("Mac 네트워크 어댑터 선택")
                if network.adapters.isEmpty || (client.selectedAdapter != nil && !network.adapters.contains(where: { $0.id == client.selectedAdapter })) {
                    Text(network.adapters.isEmpty ? "Mac에서 읽을 수 있는 활성 어댑터가 없습니다." : "선택한 어댑터가 연결되어 있지 않습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if client.networkRates == nil {
                    Text("송수신 속도 측정 중").font(.caption).foregroundStyle(.secondary)
                }
            } else if client.online && client.state?.network == nil {
                Text("Mac 서버에서 어댑터 정보를 받지 못했습니다. 서버 버전을 확인하세요.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            layout {
                HStack(spacing:12) {
                    networkMetric("왕복 지연", client.latency, unit:"ms")
                    networkMetric("Mac 다운로드", client.networkRates?.download, unit:"Mbps")
                    networkMetric("Mac 업로드", client.networkRates?.upload, unit:"Mbps")
                }
                if client.networkHistory.count > 1 {
                    Chart(client.networkHistory) { sample in
                        LineMark(x:.value("시각", sample.id), y:.value("Mbps", sample.rates.download))
                            .foregroundStyle(by:.value("방향", "다운로드"))
                        LineMark(x:.value("시각", sample.id), y:.value("Mbps", sample.rates.upload))
                            .foregroundStyle(by:.value("방향", "업로드"))
                    }.chartXScale(domain:end.addingTimeInterval(-60)...end)
                        .chartForegroundStyleScale(["다운로드":Color.purple, "업로드":Color.cyan])
                        .chartXAxis(.hidden).chartYAxis(.hidden)
                        .frame(height:72).accessibilityLabel("최근 60초 Mac 다운로드 및 업로드")
                }
            }
        }.padding(14).background(panel,in:.rect(cornerRadius:18))
    }

    private func networkMetric(_ title: String, _ value: Double?, unit: String) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.map { $0.formatted(.number.precision(.fractionLength(0...1))) + " " + unit } ?? "—")
                .font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth:.infinity,alignment:.leading)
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
    private func transportButton(_ action:String,_ title:String,_ symbol:String) -> some View {
        let primary = action == "playPause"
        return Button {
            UIImpactFeedbackGenerator(style:.light).impactOccurred()
            client.send(action)
        } label: {
            Image(systemName:symbol)
                .font(.system(size:primary ? 19 : 16,weight:.semibold))
                .foregroundStyle(primary ? Color.black : Color.white)
                .frame(minWidth:44,maxWidth:.infinity,minHeight:46)
                .background(primary ? mint : .white.opacity(0.07),in:.rect(cornerRadius:13))
        }.accessibilityLabel(title).accessibilityIdentifier("media." + action)
    }
    private var mediaControls: some View {
        HStack(spacing:6) {
            transportButton("previousTrack","이전 곡","backward.end.fill")
            transportButton("playPause","재생 / 일시정지","playpause.fill")
            transportButton("nextTrack","다음 곡","forward.end.fill")
        }
    }
    var systemPanel: some View {
        VStack(spacing:12) {
            HStack(spacing:16) {
                ring("CPU",client.state?.cpu,mint)
                ring("RAM",client.state?.ram,.orange)
            }.frame(maxHeight:116)
            Divider()
            Spacer(minLength:0)
            Text("음량").font(.subheadline.bold()).foregroundStyle(.secondary)
            VolumeDial(value:client.state?.volume) { client.send("volume",value:$0) }
                .aspectRatio(1,contentMode:.fit)
            Spacer(minLength:0)
            mediaControls
            muteButton
        }.padding(14).background(panel,in:.rect(cornerRadius:22)).disabled(!client.online || editing)
    }
    private func perform(_ spec:KeySpec, down:Bool) {
        guard !editing, client.online else { return }
        let action = spec.action
        if spec.app {
            if down { client.send("launchApp",id:String(action.dropFirst(4))) }
        } else if spec.web {
            if down && spec.valid { client.send("openWebsite",id:String(action.dropFirst(4))) }
        } else if let plugin = client.state?.plugins?.first(where:{$0.id == action}), plugin.online != false {
            client.send("plugin",id:plugin.id,down:down)
        } else if down && catalog.contains(where:{$0.0 == action}) { client.send(action) }
    }
    private func configuredKey(_ key: (String,String), density: ShortcutDensity? = nil) -> some View {
        let spec = configuration(key.0)
        let action = spec.action
        let plugin = client.state?.plugins?.first { $0.id == action }
        let builtin = catalog.first { $0.0 == action }
        let app = spec.app ? client.apps?.first { "app:"+$0.id == action } : nil
        let site = spec.web ? URL(string:String(action.dropFirst(4)))?.host : nil
        let base = app?.name ?? site ?? plugin?.title ?? builtin?.1
        let fallback = spec.fallback.isEmpty ? "연결 안 됨" : spec.fallback
        let title = action.isEmpty ? (editing ? "키 추가":"") : spec.title.isEmpty ? (base ?? fallback) : spec.title
        let custom = spec.color > 0 && KeySpec.palette.indices.contains(spec.color)
        let color = custom ? KeySpec.palette[spec.color] : tint(action)
        let symbol = spec.web ? "globe" : spec.app ? "app" : icons[action] ?? "puzzlepiece.extension"
        let pad = Pad(title:title,image:app?.image ?? plugin?.image,color:color,symbol:action.isEmpty ? "plus" : symbol,momentary:plugin != nil,density:density) { down in
            perform(spec,down:down)
        }.id(action)
         .disabled(editing || !client.online || plugin?.online == false || action.isEmpty)
         .overlay(RoundedRectangle(cornerRadius:density?.radius ?? 21).stroke(custom ? color.opacity(0.8):.clear,lineWidth:2))
         .opacity(action.isEmpty && !editing ? 0.12 : 1)
        return Group {
            if editing {
                Button {
                    editingKey = KeyTarget(id:key.0,host:client.selected,initial:spec)
                } label: {
                    pad.allowsHitTesting(false).overlay(alignment:.topTrailing) {
                        Image(systemName:"pencil.circle.fill").font(.title2).foregroundStyle(mint).padding(12)
                    }.contentShape(Rectangle())
                }.accessibilityLabel("동작 변경 "+title)
                .onDrag { dragging = key.0; return NSItemProvider(object:key.0 as NSString) }
                .dropDestination(for:String.self) { items,_ in
                    guard let from = dragging, items.first == from, slots.contains(from), from != key.0 else { return false }
                    writeKeys([from:spec,key.0:configuration(from)])
                    dragging = nil
                    return true
                }
            } else { pad }
        }
    }
    func percent(_ v: Int?) -> String { v.map { "\($0)%" } ?? "—" }
}

private func tabSwipeDirection(horizontal: CGFloat, vertical: CGFloat, projected: CGFloat) -> Int? {
    let distance = abs(horizontal)
    guard distance >= 32, distance >= abs(vertical) * 1.7 else { return nil }
    guard distance >= 65 || (horizontal * projected > 0 && abs(projected) >= 105) else { return nil }
    return horizontal < 0 ? 1 : -1
}

enum ShortcutDensity: String, CaseIterable {
    case compact, medium, spacious
    var title: String { switch self { case .compact: "좁게"; case .medium: "중간"; case .spacious: "넓게" } }
    var columns: Int { switch self { case .compact: 6; case .medium: 4; case .spacious: 3 } }
    var icon: CGFloat { switch self { case .compact: 36; case .medium: 46; case .spacious: 58 } }
    var label: CGFloat { switch self { case .compact: 12; case .medium: 15; case .spacious: 17 } }
    var height: CGFloat { switch self { case .compact: 82; case .medium: 98; case .spacious: 123 } }
    var gap: CGFloat { switch self { case .compact: 6; case .medium: 8; case .spacious: 10 } }
    var radius: CGFloat { switch self { case .compact: 12; case .medium: 15; case .spacious: 18 } }
}

struct Pad: View {
    let title: String
    let image: String?
    let color: Color
    var symbol: String = "puzzlepiece.extension"
    var momentary = false
    var density: ShortcutDensity? = nil
    let edge: (Bool) -> Void
    @GestureState private var pressed = false
    @State private var sent = false
    func release() { if sent { sent = false; edge(false) } }
    var body: some View {
        let radius: CGFloat = density?.radius ?? 21
        let gap: CGFloat = density.map { $0.gap - 2 } ?? 14
        let symbolSize: CGFloat = density.map { $0.icon * 0.76 } ?? 44
        let imageSize: CGFloat = density?.icon ?? 38
        let caption: Font = density.map { .system(size:$0.label,weight:.semibold) } ?? .title3.bold()
        VStack(spacing:gap) {
            if let image, image.hasPrefix("data:image/"), let tail = image.split(separator:",",maxSplits:1).last,
               let data = Data(base64Encoded:String(tail)), let bitmap = UIImage(data:data) {
                Image(uiImage:bitmap).resizable().scaledToFit().frame(height:imageSize)
            } else {
                Image(systemName: symbol).font(.system(size: symbolSize, weight: .medium)).foregroundStyle(color)
            }
            Text(title).font(caption).lineLimit(density == nil ? 2 : 1).minimumScaleFactor(density == nil ? 0.65 : 0.8).multilineTextAlignment(.center)
        }.padding(density == .compact ? 3 : 6).frame(maxWidth:.infinity,maxHeight:.infinity)
         .background(LinearGradient(colors:[Color(red:0.14,green:0.18,blue:0.24),Color(red:0.085,green:0.11,blue:0.16)],startPoint:.top,endPoint:.bottom),in:.rect(cornerRadius:radius))
        .overlay(RoundedRectangle(cornerRadius:radius).stroke(pressed ? Color.mint:.white.opacity(0.10),lineWidth:pressed ? 3:1))
        .scaleEffect(pressed ? 0.95:1).animation(.easeOut(duration:0.1),value:pressed)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0).updating($pressed) { _, p, _ in p = true }
            .onChanged { _ in if !sent { sent = true; UIImpactFeedbackGenerator(style:.light).impactOccurred(); edge(true) } }.onEnded { _ in release() },
                 including:momentary ? .all : .none)
        .onTapGesture { if !momentary { UIImpactFeedbackGenerator(style:.light).impactOccurred(); edge(true); edge(false) } }
        .onChange(of:pressed) { _, down in if !down { release() } }.onDisappear { release() }
        .accessibilityElement(children:.ignore).accessibilityLabel(title)
        .accessibilityAddTraits(.isButton).accessibilityAction { edge(true); edge(false) }
    }
}
struct VolumeJog {
    private(set) var level: Double
    private var previous: Double?
    init(_ value:Int) { level = Double(value) }
    mutating func turn(to angle:Double?) {
        defer { previous = angle }
        guard let angle, let previous else { return }
        let delta = angle - previous
        level = min(100,max(0,level + atan2(sin(delta),cos(delta)) * 100 / (2 * .pi)))
    }
}

struct VolumeDial: View {
    let value: Int?
    let change: (Int) -> Void
    @State private var jog: VolumeJog?
    @State private var pending: Int?
    @State private var lastSent: Int?
    @State private var lastTime = Date.distantPast
    @GestureState private var touching = false
    private var shown: Int { jog.map { Int($0.level.rounded()) } ?? pending ?? value ?? 0 }
    private let mint = Color(red:0.18,green:0.92,blue:0.76)
    private func send(_ next:Int) {
        lastTime = Date()
        lastSent = next
        pending = next
        change(next)
    }
    private func rotate(_ point:CGPoint, size:CGFloat) {
        guard let value else { return }
        let dx = point.x - size/2, dy = point.y - size/2
        var current = jog ?? VolumeJog(pending ?? value)
        current.turn(to:hypot(dx,dy) < size * 0.2 ? nil : atan2(Double(dy),Double(dx)))
        let next = Int(current.level.rounded())
        let before = shown
        jog = current
        if next/5 != before/5 { UISelectionFeedbackGenerator().selectionChanged() }
        if next != before && lastSent != next && Date().timeIntervalSince(lastTime) >= 0.15 { send(next) }
    }
    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width,geo.size.height)
            let progress = Double(shown)/100
            ZStack {
                Canvas { context, bounds in
                    let radius = min(bounds.width,bounds.height)/2
                    context.translateBy(x:radius,y:radius)
                    for i in 0...50 {
                        let a = (Double(i)*6 - 150) * .pi / 180
                        let major = i.isMultiple(of:5)
                        let point = CGPoint(x:sin(a)*radius,y: -cos(a)*radius)
                        var tick = Path()
                        tick.move(to:point.applying(.init(scaleX:0.98,y:0.98)))
                        let length = major ? 0.86 : 0.91
                        tick.addLine(to:point.applying(.init(scaleX:length,y:length)))
                        context.stroke(tick,with:.color(i * 2 <= shown ? mint : .white.opacity(0.24)),lineWidth:major ? 2 : 1)
                    }
                }
                Circle().fill(LinearGradient(colors:[Color(red:0.23,green:0.3,blue:0.4),Color(red:0.08,green:0.12,blue:0.19)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    .overlay(Circle().stroke(.white.opacity(0.15))).padding(size*0.105)
                    .shadow(color:.black.opacity(0.38),radius:5,y:4)
                Capsule().fill(mint).frame(width:max(3,size*0.025),height:size*0.085)
                    .offset(y: -size*0.32).rotationEffect(.degrees(progress*300-150))
                Text(value == nil ? "—" : "\(shown)%")
                    .font(.system(size:size*0.185,weight:.bold,design:.rounded)).monospacedDigit()
            }
            .frame(width:size,height:size).contentShape(Circle())
            .gesture(DragGesture(minimumDistance:0).updating($touching) { _,state,_ in state = true }
                .onChanged { rotate($0.location,size:size) }
                .onEnded { _ in
                    if jog != nil && shown != (lastSent ?? value) { send(shown) }
                    jog = nil
                })
            .onChange(of:touching) { _,active in if !active { jog = nil } }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .onChange(of:value) { _,new in if pending == new { pending = nil } }
        .task(id:lastTime) {
            guard pending != nil else { return }
            do { try await Task.sleep(for:.seconds(2)) } catch { return }
            pending = nil
        }
        .onChange(of:pending) { _,new in if new == nil { lastSent = nil } }
        .accessibilityElement(children:.ignore).accessibilityLabel("음량").accessibilityIdentifier("media.volume")
        .accessibilityValue(value == nil ? "—" : "\(shown)%")
        .accessibilityAdjustableAction { direction in send(max(0,min(100,shown + (direction == .increment ? 5 : -5)))) }
        .disabled(value == nil)
    }
}

private struct SessionRow: Identifiable {
    let provider: String
    let agent: DeckState.Usage.Agent
    let total: Int
    var id: String { agent.link ?? provider + (agent.name ?? "") }
    var active: Bool { ["running","active"].contains(agent.status ?? "") }
    var tokens: Int? {
        guard let input = agent.input, let output = agent.output else { return nil }
        return input + output
    }
    var status: String {
        if active { return "실행 중" }
        return ["idle":"유휴","waiting":"승인 대기","ended":"종료","open":"열림"][agent.status ?? ""] ?? "미확인"
    }
}

private struct SessionBudget: View {
    @AppStorage private var amount: Int
    @State private var entry = ""
    let tokens: Int?
    init(link: String, tokens: Int?) {
        _amount = AppStorage(wrappedValue:0,"budget."+link)
        self.tokens = tokens
    }
    var body: some View {
        Section("세션 일일 예산") {
            if let tokens { LabeledContent("오늘 총 사용량",value:tokens.formatted()) }
            HStack {
                TextField("토큰 수 입력",text:$entry).keyboardType(.numberPad)
                Button("저장") { if let n = Int(entry) { amount = n } }
                    .disabled(!(1...1_000_000_000_000).contains(Int(entry) ?? 0))
                    .buttonStyle(.bordered)
            }
            if amount > 0 {
                LabeledContent("설정 예산",value:amount.formatted())
                if let tokens {
                    LabeledContent(tokens > amount ? "초과량":"남은 예산",value:abs(amount-tokens).formatted())
                }
                Button("예산 해제") { amount = 0; entry = "" }
            }
            Text("이 iPad의 표시 기준입니다. 계정 한도나 실행에는 영향을 주지 않습니다.").font(.caption).foregroundStyle(.secondary)
        }.onAppear { if amount > 0 { entry = String(amount) } }
    }
}

private struct SessionTile: View {
    let row: SessionRow
    let color: Color
    @AppStorage private var budget: Int
    init(row: SessionRow,color: Color) {
        self.row = row
        self.color = color
        _budget = AppStorage(wrappedValue:0,"budget."+row.id)
    }
    var ratio: Double? {
        let base = budget > 0 ? budget : row.total
        guard let n = row.tokens, base > 0 else { return nil }
        return Double(n)/Double(base)
    }
    var percent: String {
        guard let r = ratio else { return "—" }
        if r > 0 && r < 0.001 { return "<0.1%" }
        return (r*100).formatted(.number.precision(.fractionLength(0...1)))+"%"
    }
    var body: some View {
        let statusColor: Color = row.active ? .mint : row.agent.status == "waiting" ? .orange : .gray
        let accent = budget > 0 && (ratio ?? 0) > 1 ? Color.orange : color
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                VStack(spacing: 3) {
                    HStack(spacing: 3) {
                        Image(systemName: Monitor.symbol(row.provider))
                        Text(row.provider.capitalized)
                        Spacer(minLength: 2)
                        Circle().fill(statusColor).frame(width: 5, height: 5)
                        Text(row.status).foregroundStyle(statusColor)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
                    Text(row.agent.name ?? "세션")
                        .font(.system(size: 15, weight: .bold))
                        .minimumScaleFactor(0.85)
                    Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                        Circle().strokeBorder(.white.opacity(0.12), lineWidth: 4)
                        Circle().inset(by: 2).trim(from: 0, to: min(1, max(0, ratio ?? 0)))
                            .stroke(accent, lineWidth: 4)
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text(row.tokens?.formatted() ?? "기록 없음")
                                .font(.system(size: 15, weight: .bold))
                                .accessibilityLabel("오늘 사용 토큰 " + (row.tokens?.formatted() ?? "기록 없음"))
                            Text((budget > 0 ? "예산 " : "") + percent)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        .monospacedDigit().padding(.horizontal, 8)
                    }
                    .layoutPriority(-1)
                    HStack(spacing: 4) {
                        Text("최근 활동")
                        if let t = row.agent.updated {
                            Text(Date(timeIntervalSince1970: t), format: .relative(presentation: .numeric))
                        } else { Text("—") }
                    }.font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.55)
                .padding(.horizontal, 9).padding(.vertical, 8)
            }
        .background(LinearGradient(colors:[Color(red:0.09,green:0.14,blue:0.23),Monitor.panel],startPoint:.topLeading,endPoint:.bottomTrailing),in:.rect(cornerRadius:19))
        .overlay(RoundedRectangle(cornerRadius:19).stroke(.white.opacity(0.09)))
        .contentShape(Rectangle())
    }
}

private struct Monitor: View {
    let state: DeckState?
    let width: CGFloat
    @State private var detail: DetailTarget?
    @State private var filter = ""
    @State private var onlyLive = false
    @State private var byTokens = false
    @State private var expandedQuota = false
    static let panel = Color(red:0.07,green:0.11,blue:0.18)
    let ids = ["codex","claude","gemini"]
    static func symbol(_ id:String) -> String { id == "codex" ? "terminal" : id == "claude" ? "sun.max" : "sparkles" }
    func tint(_ id:String) -> Color {
        id == "codex" ? .mint : id == "claude" ? .orange : Color(red:0.6,green:0.65,blue:1)
    }
    var sessions: [SessionRow] {
        var result = [SessionRow]()
        for u in state?.usage ?? [] {
            let id = u.id.lowercased()
            if !filter.isEmpty && filter != id { continue }
            let total = (u.input ?? 0) + (u.output ?? 0)
            for agent in u.agents ?? [] {
                let row = SessionRow(provider:id,agent:agent,total:total)
                if !onlyLive || row.active { result.append(row) }
            }
        }
        return result.sorted {
            if byTokens && $0.tokens != $1.tokens { return ($0.tokens ?? -1) > ($1.tokens ?? -1) }
            if $0.agent.updated == $1.agent.updated { return $0.id < $1.id }
            return ($0.agent.updated ?? 0) > ($1.agent.updated ?? 0)
        }
    }
    func account(_ id:String) -> some View {
        let q = state?.quota?[id]
        let color = tint(id)
        return Button { filter = filter == id ? "" : id } label: {
            VStack(alignment:.leading,spacing:8) {
                Label(id.capitalized,systemImage:Self.symbol(id)).font(.headline).foregroundStyle(color)
                if !expandedQuota {
                    if let window = q?.windows?.first {
                        HStack {
                            Text(window.label)
                            Spacer()
                            Text(window.remaining.formatted(.number.precision(.fractionLength(0...1)))+"% 남음")
                        }.font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                        ProgressView(value:window.remaining,total:100).tint(color)
                    } else {
                        Text("한도 미확인").font(.caption).foregroundStyle(.secondary)
                    }
                } else if let windows = q?.windows, !windows.isEmpty {
                    ForEach(Array(windows.enumerated()),id:\.offset) { _,w in
                        HStack {
                            Text(w.label)
                            Spacer()
                            Text(w.remaining.formatted(.number.precision(.fractionLength(0...2)))+"% 남음").bold()
                        }.font(.subheadline)
                        ProgressView(value:w.remaining,total:100).tint(color)
                        if let t = w.reset { Text("초기화 "+Date(timeIntervalSince1970:t).formatted()).font(.caption).foregroundStyle(.secondary) }
                    }
                    if id=="claude" || id=="gemini" { Text(q?.note ?? "").font(.caption2).foregroundStyle(.secondary) }
                } else {
                    Text("한도 미확인").font(.subheadline.bold())
                    Text(q?.note ?? "한도 조회 중…").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }.padding(expandedQuota ? 16 : 9).frame(maxWidth:.infinity,alignment:.leading)
            .background(Self.panel,in:.rect(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(filter==id ? color:.white.opacity(0.09)))
        }
    }
    private var sessionList: some View {
        let rows = sessions
        let usableWidth = detail != nil && width > 780 ? width - 360 : width
        let cols = max(1, min(8, Int((usableWidth + 6) / 146)))
        return VStack(alignment:.leading,spacing:10) {
            Picker("서비스",selection:$filter) {
                Text("전체").tag("")
                ForEach(ids,id:\.self) { Text($0.capitalized).tag($0) }
            }.pickerStyle(.segmented).frame(maxWidth:550).frame(maxWidth:.infinity)
            if usableWidth > 690 || (!expandedQuota && usableWidth > 450) {
                HStack(alignment:.top,spacing:14) { ForEach(ids,id:\.self) { account($0) } }.fixedSize(horizontal:false,vertical:true)
            } else {
                ForEach(ids,id:\.self) { account($0) }
            }
            HStack {
                Text("세션 \(rows.count)").font(.title3.bold())
                Spacer()
                Button { expandedQuota.toggle() } label: {
                    Label(expandedQuota ? "한도 접기" : "한도 상세", systemImage: expandedQuota ? "chevron.up" : "chevron.down")
                }.frame(minHeight: 40).padding(.trailing, 8)
                Button { onlyLive.toggle() } label: {
                    Label("실행 중만",systemImage:onlyLive ? "checkmark.circle.fill":"circle")
                }.foregroundStyle(onlyLive ? Color.mint:.secondary)
                Button { byTokens.toggle() } label: {
                    Label(byTokens ? "토큰 사용량순":"최근 활동순",systemImage:"arrow.up.arrow.down")
                }.padding(.leading,10)
            }.font(.subheadline).frame(minHeight:42)
            Text("원 안의 숫자는 오늘 사용 토큰 수입니다. 비율은 서비스별 오늘 토큰 비중 또는 설정한 예산의 사용률입니다.").font(.caption).foregroundStyle(.secondary)
            if let note = state?.usage?.first(where:{$0.id==filter})?.note { Text(note).font(.caption).foregroundStyle(.secondary) }
            if rows.isEmpty {
                ContentUnavailableView(state == nil ? "Mac 연결 대기 중" : onlyLive ? "실행 중인 세션이 없습니다":"오늘 기록된 세션이 없습니다",systemImage:"rectangle.stack")
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:cols),spacing:10) {
                ForEach(rows) { row in
                    Button {
                        withAnimation(.easeInOut(duration:0.2)) {
                            detail = DetailTarget(provider:row.provider,agent:row.agent)
                        }
                    } label: {
                        SessionTile(row:row,color:tint(row.provider))
                    }
                }
            }
        }.padding(2)
    }

    var body: some View {
        let split = width > 780
        let drawerWidth = min(350, width * (split ? 0.42 : 0.88))
        HStack(spacing:split && detail != nil ? 12 : 0) {
            ScrollView { sessionList }
                .frame(maxWidth:.infinity)
                .overlay(alignment:.trailing) {
                    if !split, let detail { drawer(detail).frame(width:drawerWidth) }
                }
            if split, let detail { drawer(detail).frame(width:drawerWidth) }
        }
    }

    private func drawer(_ target: DetailTarget) -> some View {
        TaskDetail(target:target, closePanel: {
            withAnimation(.easeInOut(duration:0.2)) { detail = nil }
        })
        .id(target.id)
        .background(Self.panel)
        .clipShape(.rect(cornerRadius:16))
        .overlay(RoundedRectangle(cornerRadius:16).stroke(.white.opacity(0.12)))
        .shadow(radius:8)
        .transition(.move(edge:.trailing).combined(with:.opacity))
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
    var closePanel: (() -> Void)? = nil
    private func close() {
        if let closePanel { closePanel() } else { dismiss() }
    }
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
                        LabeledContent("모델",value:a.model ?? "미확인")
                        LabeledContent("상태",value:["active":"실행 중","idle":"유휴","ended":"종료","waiting":"입력 대기","open":"열림"][a.status ?? ""] ?? "미확인")
                        if let t = a.updated { LabeledContent("최근 기록",value:Date(timeIntervalSince1970:t).formatted()) }
                        if let i = a.input { LabeledContent("오늘 입력 토큰",value:i.formatted()) }
                        if let o = a.output { LabeledContent("오늘 출력 토큰",value:o.formatted()) }
                    }
                    Section("스킬 및 MCP 호출 기록") {
                        if let skills = a.skills, !skills.isEmpty {
                            ForEach(skills,id:\.self) { Label($0,systemImage:"sparkles") }
                        }
                        if let tools = a.mcp, !tools.isEmpty {
                            ForEach(tools,id:\.self) { tool in
                                Label(String(tool.dropFirst("mcp__".count)).replacingOccurrences(of:"__",with:" · "),
                                      systemImage:"point.3.connected.trianglepath.dotted")
                            }
                        }
                        if (a.skills ?? []).isEmpty && (a.mcp ?? []).isEmpty {
                            Text("이 세션에서 확인된 호출이 없습니다.").foregroundStyle(.secondary)
                        }
                        Text("로컬 기록 기준 · MCP 연결 상태는 별도로 확인해야 합니다.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let a = agent, let link = a.link {
                    SessionBudget(link:link,tokens:a.input.flatMap { i in a.output.map { i + $0 } })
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
            .toolbar { Button("닫기") { close() } }
            .confirmationDialog("종료하시겠습니까?",isPresented:$confirm,titleVisibility:.visible) {
                Button("종료",role:.destructive) {
                    guard let p = selected, p.id == process?.id, client.online else { return }
                    pending = true
                    client.send("stopProcess",id:p.id)
                }
                Button("취소",role:.cancel) {}
            } message: { Text("\(selected?.name ?? "") · PID \(String(selected?.pid ?? 0))\n저장하지 않은 내용과 해당 프로세스의 작업이 사라질 수 있습니다.") }
        }.onChange(of:client.stopped) { _,id in if pending && id == selected?.id { close() } }
        .onChange(of:client.actionError) { _,error in if pending && error != nil { pending = false } }
        .onChange(of:client.online) { _,online in if !online { close() } }
        .task {
            while !Task.isCancelled && client.online {
                if !pending { client.send("processList") }
                try? await Task.sleep(nanoseconds:4_000_000_000)
            }
        }
    }
}

private struct KeySpec: Codable {
    var action: String
    var title = ""
    var color = 0
    var fallback = ""
    static let palette: [Color] = [.secondary,.mint,.cyan,.blue,.purple,.pink,.orange,.yellow]
    var web: Bool { action.hasPrefix("web:") }
    var app: Bool { action.hasPrefix("app:") }
    static func website(_ raw:String) -> String {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.lowercased().hasPrefix("https://") { return "https://" + value.dropFirst(8) }
        if value.isEmpty || value.contains("://") || value.hasPrefix("/") { return value }
        return "https://" + value
    }
    var valid: Bool {
        if !web { return true }
        let address = String(action.dropFirst(4))
        guard address.hasPrefix("https://"), address.utf8.count <= 2048,
              !address.dropFirst(8).prefix(while: { !"?#".contains($0) }).contains("://"),
              !address.contains("\\"),address.rangeOfCharacter(from:.whitespacesAndNewlines)==nil,
              let url = URL(string:address), url.host?.isEmpty == false else { return false }
        return url.user == nil && url.password == nil
    }
}
private struct KeyTarget: Identifiable {
    let id: String
    let host: String
    let initial: KeySpec
}
private struct KeyEditor: View {
    @EnvironmentObject var client: Client
    @Environment(\.dismiss) private var dismiss
    let catalog: [(String,String)]
    let save: (KeySpec)->Void
    @State private var spec: KeySpec
    @State private var tab = 0
    @State private var search = ""
    @State private var address = ""
    init(initial: KeySpec, catalog: [(String,String)], save:@escaping (KeySpec)->Void) {
        self.catalog = catalog
        self.save = save
        _spec = State(initialValue:initial)
        if initial.web {
            _tab = State(initialValue:1)
            _address = State(initialValue:String(initial.action.dropFirst(4)))
        }
    }
    private var label: String {
        if spec.web { return URL(string:KeySpec.website(address))?.host ?? "웹사이트" }
        if let builtin = catalog.first(where:{$0.0 == spec.action}) { return builtin.1 }
        return spec.fallback.isEmpty ? "빈 키" : spec.fallback
    }
    func select(_ action: String,_ name: String) {
        spec.action = action
        spec.fallback = name
    }
    func choice(_ id:String,_ name:String,_ image:String? = nil) -> some View {
        Button {
            select(id,name)
        } label: {
            HStack(spacing:14) {
                if let image,let tail = image.split(separator:",").last,let data = Data(base64Encoded:String(tail)),let bitmap = UIImage(data:data) {
                    Image(uiImage:bitmap).resizable().frame(width:36,height:36)
                } else { Image(systemName:"square.grid.2x2").frame(width:36) }
                Text(name).foregroundStyle(.primary)
                Spacer()
                if spec.action == id { Image(systemName:"checkmark.circle.fill").foregroundStyle(.mint) }
            }.frame(minHeight:44).contentShape(Rectangle())
        }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing:14) {
                Picker("종류",selection:$tab) {
                    Text("Mac 앱").tag(0)
                    Text("웹사이트").tag(1)
                    Text("기본 동작").tag(2)
                    Text("플러그인").tag(3)
                }.pickerStyle(.segmented).padding(.horizontal)
                HStack {
                    Text("선택").foregroundStyle(.secondary)
                    Text(label).lineLimit(1).bold()
                    Spacer()
                    Button("빈 키로 변경") { save(KeySpec(action:"")); dismiss() }.foregroundStyle(.orange)
                }.padding(.horizontal)
                TextField("표시 이름 · 기본값은 \(label)",text:$spec.title).textFieldStyle(.roundedBorder).padding(.horizontal)
                HStack(spacing:12) {
                    ForEach(KeySpec.palette.indices,id:\.self) { i in
                        Button { spec.color = i } label: {
                            Circle().fill(KeySpec.palette[i]).frame(width:29,height:29)
                                .overlay { if spec.color == i { Image(systemName:"checkmark").bold().foregroundStyle(.white) } }
                                .frame(minHeight:40)
                        }.accessibilityLabel(["자동","민트","하늘","파랑","보라","분홍","주황","노랑"][i])
                    }
                }
                if tab == 0 {
                    HStack {
                        TextField("설치된 앱 검색",text:$search).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        Button("새로고침",systemImage:"arrow.clockwise") { client.send("listApps") }.disabled(!client.online)
                    }.padding(.horizontal)
                }
                List {
                    if tab == 0 {
                        if let apps = client.apps {
                            let matches = apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.alias.localizedCaseInsensitiveContains(search) }
                            if matches.isEmpty { Text("검색 결과 없음") }
                            ForEach(matches) { item in choice("app:"+item.id,item.name,item.image) }
                        } else {
                            Text(client.online ? "Mac 앱 목록을 가져오는 중…":"Mac에 연결해 주세요.")
                        }
                    } else if tab == 1 {
                        Section("HTTPS 주소") {
                            TextField("https://example.com",text:$address)
                                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .onChange(of:address) { _,value in select("web:"+KeySpec.website(value),"웹사이트") }
                            if !spec.web || !spec.valid { Text("로그인 정보가 없는 HTTPS 주소를 입력하세요.").foregroundStyle(.orange) }
                        }
                    } else if tab == 2 {
                        ForEach(catalog,id:\.0) { item in choice(item.0,item.1) }
                    } else {
                        if (client.state?.plugins ?? []).isEmpty { Text("연결된 플러그인 없음") }
                        ForEach(client.state?.plugins ?? []) { item in choice(item.id,item.title ?? item.id,item.image) }
                    }
                }
            }.navigationTitle("키 편집").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("저장") {
                        spec.title = String(spec.title.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
                        save(spec); dismiss()
                    }.disabled(!spec.valid || (tab == 1 && !spec.web) || spec.action.isEmpty)
                }
            }
        }.buttonStyle(.automatic)
    }
}
