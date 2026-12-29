import AppKit
import CoreImage.CIFilterBuiltins
import Sparkle
import SwiftUI

private let service = "local.pulsedeck.ipad"

private struct CommandResult: Sendable {
    let ok: Bool
    let text: String
}

private func run(_ program: URL, _ arguments: [String], environment: [String: String]? = nil,
                 directory: URL? = nil) -> CommandResult {
    let process = Process()
    process.executableURL = program
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = directory
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    do {
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(ok: process.terminationStatus == 0, text: String(decoding: data, as: UTF8.self))
    } catch {
        return CommandResult(ok: false, text: error.localizedDescription)
    }
}

@main
struct PulseDeckMac: App {
    private let updates = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        WindowGroup("PulseDeck") { MacHome().frame(minWidth: 480, minHeight: 520) }
            .defaultSize(width: 540, height: 660)
            .commands {
                CommandGroup(after: .appInfo) { UpdateMenu(updater: updates.updater) }
            }
        Settings { UpdateSettings(updater: updates.updater) }
    }
}

private struct UpdateMenu: View {
    let updater: SPUUpdater
    @State private var available = false

    var body: some View {
        Button("업데이트 확인…", action: updater.checkForUpdates)
            .disabled(!available)
            .onReceive(updater.publisher(for: \.canCheckForUpdates)) { available = $0 }
    }
}

private struct UpdateSettings: View {
    let updater: SPUUpdater
    @State private var check = true
    @State private var install = false

    var body: some View {
        Form {
            Toggle("업데이트 자동 확인", isOn: Binding(get: { check }, set: { updater.automaticallyChecksForUpdates = $0 }))
            Toggle("업데이트 자동 설치", isOn: Binding(get: { install }, set: { updater.automaticallyDownloadsUpdates = $0 }))
                .disabled(!check)
        }
        .padding(24).frame(width: 340)
        .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)) { check = $0 }
        .onReceive(updater.publisher(for: \.automaticallyDownloadsUpdates)) { install = $0 }
    }
}

private struct MacHome: View {
    @State private var online = false
    @State private var busy = false
    @State private var message = ""
    @State private var tabletName = "iPad"
    @State private var usb = true
    @State private var ip = ""
    @State private var qr: CGImage?
    @State private var password = ""
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let bundle = Bundle.main.resourceURL!.appending(path: "server")
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    @AppStorage("server.lastStartedBuild") private var lastStartedBuild = ""

    private var python: URL { bundle.appending(path: "python/bin/python3.12") }
    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PULSE_PYTHON"] = python.path
        env["PULSE_OPENSSL"] = "/usr/bin/openssl"
        return env
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 46, height: 46)
                    VStack(alignment: .leading) {
                        Text("PulseDeck").font(.title.bold())
                        Label(online ? "Mac 서버 실행 중" : "Mac 서버 중지됨",
                              systemImage: online ? "checkmark.circle.fill" : "stop.circle")
                            .foregroundStyle(online ? Color.green : .secondary)
                    }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                }
                HStack {
                    Button(online ? "서버 다시 시작" : "서버 시작") { start() }.buttonStyle(.borderedProminent)
                    Button("서버 중지") { stop() }.disabled(!online)
                    Button("Mac 제어 권한") { openGuide() }
                    Spacer()
                    Button("로그 열기") {
                        NSWorkspace.shared.open(home.appending(path: "Library/Application Support/PulseDeck/runtime/server.log"))
                    }
                }.disabled(busy)
                Divider()
                Text("iPad 연결").font(.headline)
                TextField("iPad 이름", text: $tabletName)
                Toggle("USB 케이블로 연결", isOn: $usb)
                if !usb { TextField("Mac 사설 IPv4", text: $ip) }
                Button("등록 QR 만들기") { issue() }
                    .disabled(busy || !online || tabletName.trimmingCharacters(in: .whitespaces).isEmpty)
                if let qr {
                    Image(qr, scale: 1, label: Text("PulseDeck 등록 QR"))
                        .resizable().interpolation(.none).scaledToFit().frame(maxWidth: 390)
                        .frame(maxWidth: .infinity)
                    Text("iPad의 Mac 연결 관리에서 QR을 스캔한 뒤 아래 암호를 입력하세요.")
                }
                if !password.isEmpty {
                    Text(password).font(.body.monospaced()).textSelection(.enabled)
                    Button("등록 화면 닫기") { qr = nil; password = "" }
                }
                if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
            }.padding(24)
        }
        .task {
            online = await Task.detached { serverRunning() }.value
            if online && !lastStartedBuild.isEmpty && lastStartedBuild != build { start() }
        }
    }

    private func start() {
        busy = true; message = ""
        let bundle = self.bundle
        let env = environment
        Task {
            let result = await Task.detached {
                let stop = run(URL(fileURLWithPath: "/bin/zsh"), [bundle.appending(path: "Stop.command").path])
                guard stop.ok else { return stop }
                let server = run(URL(fileURLWithPath: "/bin/zsh"), [bundle.appending(path: "Start.command").path], environment: env)
                guard server.ok else { return server }
                let collector = run(bundle.appending(path: "python/bin/python3.12"),
                                    [bundle.appending(path: "tools/quota-input.py").path, "install-claude"], environment: env)
                let status = collector.ok ? "Claude Code 한도 수집기 연결 완료" : "Claude Code 수집기: " + collector.text
                return CommandResult(ok: true, text: server.text + status)
            }.value
            online = result.ok
            if result.ok { lastStartedBuild = build }
            message = result.text
            busy = false
        }
    }

    private func stop() {
        busy = true
        let script = bundle.appending(path: "Stop.command")
        Task {
            let result = await Task.detached { run(URL(fileURLWithPath: "/bin/zsh"), [script.path]) }.value
            if result.ok { online = false }
            message = result.text
            busy = false
        }
    }

    private func openGuide() {
        let launcher = Process()
        launcher.executableURL = bundle.appending(path: "tools/Launcher")
        launcher.arguments = ["permissions"]
        do { try launcher.run() }
        catch { message = error.localizedDescription }
    }

    private func issue() {
        busy = true; message = ""; qr = nil; password = ""
        let script = bundle.appending(path: "tools/devices.py")
        let mode = usb ? ["--usb"] : ["--host", ip.trimmingCharacters(in: .whitespaces)]
        let arguments = [script.path, "issue"] + mode + ["--", tabletName]
        let env = environment
        let interpreter = python
        Task {
            defer { busy = false }
            let result = await Task.detached { run(interpreter, arguments, environment: env) }.value
            guard result.ok else { message = result.text; return }
            let lines = result.text.split(separator: "\n")
            guard let fileLine = lines.first(where: { $0.hasPrefix("File: ") }),
                  let passLine = lines.first(where: { $0.hasPrefix("Password: ") }) else {
                message = "등록 파일을 만들지 못했습니다."
                return
            }
            let file = URL(fileURLWithPath: String(fileLine.dropFirst(6)))
            guard let data = try? Data(contentsOf: file), let payload = EnrollmentQR.encode(data),
                  let image = makeQR(payload) else {
                message = "QR이 너무 큽니다. Finder에서 연결 파일을 사용하세요."
                NSWorkspace.shared.activateFileViewerSelecting([file])
                password = String(passLine.dropFirst(10))
                return
            }
            qr = image
            password = String(passLine.dropFirst(10))
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func makeQR(_ payload: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = payload.utf8.count <= 3_300 ? "M" : "L"
        guard let raw = filter.outputImage else { return nil }
        let extent = raw.extent.insetBy(dx: -4, dy: -4)
        let image = raw.composited(over: CIImage(color: .white).cropped(to: extent))
        return CIContext().createCGImage(image, from: extent)
    }
}

private func serverRunning() -> Bool {
    let result = run(URL(fileURLWithPath: "/bin/launchctl"), ["list", service])
    return result.ok && result.text.contains("\"PID\"")
}
