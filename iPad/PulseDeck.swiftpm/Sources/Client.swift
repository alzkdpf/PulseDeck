import Foundation
import Combine
import Security
import CryptoKit
import Network

struct InstalledApp: Identifiable, Decodable {
    let id, name, alias: String
    let image: String?
}

struct MacProcess: Decodable, Identifiable {
    let id, name, kind, started: String
    let pid, parent, memory: Int
    let cpu: Double
    let allowed: Bool
    let links: [String]
    var ram: String { String(format:"%.1f MB", Double(memory)/1024) }
    var load: String { String(format:"%.1f%%",cpu) }
}

struct DeckState: Decodable {
    struct MacKey: Identifiable, Decodable {
        let id, name, keys: String
        let action, icon: String?
    }
    let macKeys: [MacKey]?
    struct Network: Decodable { let download, upload: Double }
    struct NetworkAdapters: Decodable {
        struct Adapter: Decodable, Identifiable {
            let id: String
            let name: String?
            let rates: Network?
            var label: String { name.map { "\($0) (\(id))" } ?? id }
        }
        let automatic: String?
        let sample: UInt64
        let adapters: [Adapter]
    }
    struct Plugin: Decodable, Identifiable {
        let id: String
        let title: String?
        let image: String?
        let plugin: String?
        let online: Bool?
    }
    struct Usage: Decodable, Identifiable {
        struct Agent: Decodable {
            let name, status, link, model: String?
            let updated: Double?
            let input, output: Int?
            let skills, mcp: [String]?
        }
        let id: String
        let input, output: Int?
        let agents: [Agent]?
        let note: String?
    }
    struct Quota: Decodable {
        struct Window: Decodable { let label: String; let remaining: Double; let reset: Double? }
        let windows: [Window]?
        let note: String?
    }
    let mac: String
    let volume, cpu, ram: Int?
    let plugins: [Plugin]?
    let usage: [Usage]?
    let quota: [String: Quota]?
    let network: Network?
    let networkAdapters: NetworkAdapters?
}

struct Pairing: Codable {
    let version: Int
    var host: String
    let port: Int
    let name, id, serverPin: String
    let identity: Data

    static let usbHost = "usb"

    static func privateIP(_ ip: String) -> Bool {
        let parts = ip.components(separatedBy: ".")
        let octets = parts.compactMap { UInt8($0) }
        guard octets.count == 4, octets.map({ String($0) }) == parts else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }

    var valid: Bool {
        func hex(_ s: String, _ length: Int) -> Bool {
            s.utf8.count == length && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        return version == 1 && port == 8744 && (host == Self.usbHost || Self.privateIP(host)) && !name.isEmpty
            && hex(id, 32) && hex(serverPin, 64) && !identity.isEmpty
    }

    static func load(_ url: URL) throws -> Pairing {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "pulsedeck" else { throw CocoaError(.fileReadCorruptFile) }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 256 * 1024
        guard let data = try file.read(upToCount: limit + 1), data.count <= limit else {
            throw CocoaError(.fileReadTooLarge)
        }
        let profile = try JSONDecoder().decode(Pairing.self, from: data)
        guard profile.valid else { throw CocoaError(.fileReadCorruptFile) }
        return profile
    }
}

private struct ClientCertificate {
    let identity: sec_identity_t
    let ca: SecCertificate
}

private struct Credential: Codable {
    var profile: Pairing
    let password, binding: String

    static func newBinding() -> String? {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    func clientIdentity() -> ClientCertificate? {
        guard profile.valid, !password.isEmpty else { return nil }
        var items: CFArray?
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        #if os(macOS)
        if #available(macOS 15, *) { options[kSecImportToMemoryOnly as String] = true }
        #endif
        guard SecPKCS12Import(profile.identity as CFData, options as CFDictionary, &items) == errSecSuccess,
              let records = items as? [[String: Any]], records.count == 1,
              let identity = records.first?[kSecImportItemIdentity as String],
              CFGetTypeID(identity as CFTypeRef) == SecIdentityGetTypeID() else { return nil }
        let key = identity as! SecIdentity
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(key, &certificate) == errSecSuccess,
              let certificate, SecCertificateCopySubjectSummary(certificate) as String? == profile.id,
              let chain = records.first?[kSecImportItemCertChain as String] as? [SecCertificate],
              chain.count == 2, let ca = chain.last, let local = sec_identity_create(key) else { return nil }
        return ClientCertificate(identity: local, ca: ca)
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "PulseDeck.mTLS",
         kSecAttrAccount as String: "hosts", kSecAttrSynchronizable as String: false]
    }

    static func read() -> [Credential]? {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &item)
        if result == errSecItemNotFound { return [] }
        guard result == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode([Credential].self, from: data)
    }

    static func save(_ list: [Credential]) -> Bool {
        let q = query
        if list.isEmpty {
            let status = SecItemDelete(q as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(list) else { return false }
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        return SecItemAdd(q.merging(attrs) { _, v in v } as CFDictionary, nil) == errSecSuccess
    }
}

private func makeConnection(ip: String, port: NWEndpoint.Port = 8744, pin: String, identity: ClientCertificate) -> NWConnection {
    let tls = NWProtocolTLS.Options()
    let options = tls.securityProtocolOptions
    sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
    sec_protocol_options_set_max_tls_protocol_version(options, .TLSv13)
    sec_protocol_options_set_local_identity(options, identity.identity)
    sec_protocol_options_set_verify_block(options, { _, trust, complete in
        let peer = sec_trust_copy_ref(trust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(peer) as? [SecCertificate], let leaf = chain.first else {
            complete(false)
            return
        }
        let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
        let fingerprint = digest.map { String(format: "%02x", $0) }.joined()
        guard fingerprint == pin,
              SecTrustSetPolicies(peer, SecPolicyCreateSSL(true, "pulsedeck.local" as CFString)) == errSecSuccess,
              SecTrustSetAnchorCertificates(peer, [identity.ca] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(peer, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(peer, false) == errSecSuccess else { complete(false); return }
        complete(SecTrustEvaluateWithError(peer, nil))
    }, .global(qos: .userInitiated))
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    return NWConnection(host: NWEndpoint.Host(ip), port: port, using: NWParameters(tls: tls, tcp: tcp))
}

// usbmuxd opens TCP from the Mac side. Relay bytes so the iPad still
// initiates TLS and can reuse its pinned server trust and client identity.
@MainActor private final class USBTunnel {
    static let loopback = "127.0.0.1"
    private var usbListener: NWListener?
    private var localListener: NWListener?
    private var usb: NWConnection?
    private var local: NWConnection?
    var onPort: ((NWEndpoint.Port) -> Void)?
    var onDisconnect: (() -> Void)?

    private func listener(port: NWEndpoint.Port) throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        return try NWListener(using: parameters)
    }

    func start() throws {
        let listener = try listener(port: 8745)
        usbListener = listener
        listener.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                if case .failed = state { self?.onDisconnect?() }
            }
        }
        listener.newConnectionHandler = { [weak self] socket in
            DispatchQueue.main.async {
                guard let self, self.usbListener != nil, self.usb == nil else {
                    socket.cancel()
                    return
                }
                self.usb = socket
                socket.start(queue: .main)
                do { try self.openLocalListener() }
                catch { self.onDisconnect?() }
            }
        }
        listener.start(queue: .main)
    }

    private func openLocalListener() throws {
        let listener = try listener(port: .any)
        localListener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            DispatchQueue.main.async {
                guard let self, let listener, self.localListener === listener else { return }
                switch state {
                case .ready:
                    if let port = listener.port { self.onPort?(port) }
                    else { self.onDisconnect?() }
                case .failed: self.onDisconnect?()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] socket in
            DispatchQueue.main.async {
                guard let self, let usb = self.usb, self.local == nil else {
                    socket.cancel()
                    return
                }
                self.local = socket
                self.localListener?.cancel()
                self.localListener = nil
                socket.start(queue: .main)
                self.forward(usb, to: socket)
                self.forward(socket, to: usb)
            }
        }
        listener.start(queue: .main)
    }

    private func forward(_ source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 32768) {
            [weak self] bytes, _, end, error in
            DispatchQueue.main.async {
                guard let self, self.usb != nil else { return }
                if error != nil { self.onDisconnect?(); return }
                destination.send(content: bytes, isComplete: end, completion: .contentProcessed {
                    [weak self] error in
                    DispatchQueue.main.async {
                        guard let self, self.usb != nil else { return }
                        if end || error != nil { self.onDisconnect?() }
                        else { self.forward(source, to: destination) }
                    }
                })
            }
        }
    }

    func stop() {
        onPort = nil
        onDisconnect = nil
        usbListener?.cancel()
        localListener?.cancel()
        usb?.cancel()
        local?.cancel()
        usbListener = nil
        localListener = nil
        usb = nil
        local = nil
    }
}

struct Host: Identifiable {
    let id, name, ip: String
}

@MainActor final class Client: ObservableObject {
    @Published var preferUSB = UserDefaults.standard.bool(forKey: "preferUSB") {
        didSet {
            UserDefaults.standard.set(preferUSB, forKey: "preferUSB")
            connect()
        }
    }
    @Published private(set) var hosts = [Host]()
    @Published private(set) var selected = ""
    @Published private(set) var state: DeckState?
    @Published private(set) var online = false
    @Published private(set) var latency: Double?
    @Published private(set) var networkHistory: [NetworkSample] = []
    @Published private var adapterPreferences = UserDefaults.standard.dictionary(forKey:"deck.networkAdapters") as? [String:String] ?? [:]
    var selectedAdapter: String? { adapterPreferences[selected] }
    var activeAdapter: String? { selectedAdapter ?? state?.networkAdapters?.automatic }
    var networkRates: DeckState.Network? {
        guard let network = state?.networkAdapters else { return state?.network }
        return network.adapters.first { $0.id == activeAdapter }?.rates
    }
    struct NetworkSample: Identifiable {
        let id: Date
        let rates: DeckState.Network
    }
    @Published private(set) var status = "Mac을 연결하세요"
    @Published private(set) var apps: [InstalledApp]?
    @Published var processes: [MacProcess]?
    @Published var stopped: String?
    @Published var actionError: String?
    @Published private(set) var checkingMacControls = false
    private var connection: NWConnection?
    private var tunnel: USBTunnel?
    private var timer: Task<Void, Never>?
    private var pending = Data()
    private var ping: (id: UInt64, time: TimeInterval)?
    private var pingID: UInt64 = 0
    private var previousNetworkSample: UInt64?
    private var controlRequest: String?
    private var controlTimeout: Task<Void,Never>?
    private let keyError = "키체인에 접근할 수 없습니다. 잠금을 해제한 뒤 다시 시도하세요."

    init() { if let list = Credential.read() { refresh(list) } }

    private func refresh(_ list: [Credential]) {
        hosts = list.map { Host(id: $0.profile.id, name: $0.profile.name, ip: $0.profile.host) }
        if !hosts.contains(where: { $0.id == selected }) { selected = hosts.first?.id ?? "" }
    }

    func pair(_ profile: Pairing, password: String, useProfileTransport: Bool = false) -> String? {
        guard var list = Credential.read() else { return keyError }
        guard let binding = list.first(where: { $0.profile.id == profile.id })?.binding ?? Credential.newBinding()
            else { return "기기 등록에 필요한 난수를 만들 수 없습니다." }
        let item = Credential(profile: profile, password: password, binding: binding)
        guard item.clientIdentity() != nil else { return "암호 또는 인증서 파일을 확인하세요." }
        list.removeAll { $0.profile.id == profile.id }
        list.insert(item, at: 0)
        guard Credential.save(list) else { return keyError }
        let usb = profile.host == Pairing.usbHost
        if useProfileTransport && preferUSB != usb {
            selected = profile.id
            preferUSB = usb
        } else {
            select(profile.id)
        }
        return nil
    }

    func update(_ id: String, ip: String?) -> String? {
        guard var list = Credential.read(), let i = list.firstIndex(where: { $0.profile.id == id }) else { return keyError }
        if let ip {
            guard Pairing.privateIP(ip) else { return "Mac의 사설 IPv4 주소를 확인하세요." }
            list[i].profile.host = ip
        } else {
            list.remove(at: i)
        }
        guard Credential.save(list) else { return keyError }
        refresh(list)
        if ip != nil { select(id) } else { connect() }
        return nil
    }

    func select(_ id: String) {
        selected = id
        connect()
    }

    func selectAdapter(_ id: String?) {
        adapterPreferences[selected] = id
        UserDefaults.standard.set(adapterPreferences,forKey:"deck.networkAdapters")
        networkHistory = []
        previousNetworkSample = nil
    }

    func stop() {
        if checkingMacControls {
            finishMacControlCheck("권한 진단 중 Mac 연결이 끊겼습니다.")
        }
        timer?.cancel()
        timer = nil
        connection?.cancel()
        connection = nil
        tunnel?.stop()
        tunnel = nil
        pending = Data()
        online = false
        latency = nil
        ping = nil
        networkHistory = []
        previousNetworkSample = nil
        apps = nil; processes = nil; stopped = nil
        state = nil
        status = "Mac을 연결하세요"
    }

    func connect() {
        stop()
        guard let list = Credential.read() else { status = keyError; return }
        refresh(list)
        guard let item = list.first(where: { $0.profile.id == selected }) else { return }
        guard let identity = item.clientIdentity() else { status = "인증서를 다시 가져오세요"; return }
        if preferUSB || item.profile.host == Pairing.usbHost {
            let tunnel = USBTunnel()
            self.tunnel = tunnel
            status = "USB 연결 대기 중 · Mac에서 PulseDeck을 실행하세요"
            tunnel.onPort = { [weak self] port in
                self?.connectTLS(item, identity: identity, ip: USBTunnel.loopback, port: port, usb: true)
            }
            tunnel.onDisconnect = { [weak self] in self?.retry() }
            do { try tunnel.start() } catch { retry() }
        } else {
            connectTLS(item, identity: identity, ip: item.profile.host)
        }
    }

    private func connectTLS(_ item: Credential, identity: ClientCertificate, ip: String,
                            port: NWEndpoint.Port = 8744, usb: Bool = false) {
        let socket = makeConnection(ip: ip, port: port, pin: item.profile.serverPin, identity: identity)
        let binding = item.binding
        connection = socket
        status = "인증 중…"
        socket.stateUpdateHandler = { [weak self, weak socket] change in
            DispatchQueue.main.async {
                guard let self, let socket, self.connection === socket else { return }
                switch change {
                case .ready:
                    self.write(["binding": binding], to: socket)
                    self.receive(socket)
                case .failed(.tls(_)), .waiting(.tls(_)):
                    self.stop()
                    self.status = "TLS 인증 실패 · 주소를 확인하고 기존 인증서를 폐기 후 재발급하세요"
                case .failed, .cancelled: self.retry()
                case .waiting:
                    if !usb { self.status = "로컬 네트워크 접근과 Mac 주소를 확인하세요" }
                default: break
                }
            }
        }
        socket.start(queue: .main)
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if !Task.isCancelled { self?.retry() }
        }
    }

    private func retry() {
        stop()
        status = "연결 끊김 · 재시도 중"
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { self?.connect() }
        }
    }

    private func receive(_ socket: NWConnection) {
        socket.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak socket] bytes, _, end, error in
            DispatchQueue.main.async {
                guard let self, let socket, self.connection === socket else { return }
                if let bytes, !self.consume(bytes) {
                    self.stop()
                    self.status = "Mac 응답 형식을 확인하세요"
                    return
                }
                if end || error != nil {
                    if self.online || self.tunnel != nil { self.retry() }
                    else {
                        self.stop()
                        self.status = "등록 거부 또는 연결 중단 · 반복되면 인증서를 폐기 후 재발급하세요"
                    }
                } else { self.receive(socket) }
            }
        }
    }

    private struct Ack: Decodable { let ok: Bool; let error, stopped, controlStatus, controlRequest: String?; let pong: UInt64?; let processes: [MacProcess]?; let apps: [InstalledApp]? }
    private func consume(_ data: Data) -> Bool {
        let limit = 8 * 1024 * 1024
        let start = pending.endIndex
        pending.append(data)
        var cursor = start
        var frameStart = pending.startIndex
        let decoder = JSONDecoder()
        while let newline = pending[cursor...].firstIndex(of: 10) {
            // A single TLS read can contain several acknowledgements and state updates.
            let frame = pending[frameStart..<newline]
            guard frame.count <= limit else { return false }
            if let snapshot = try? decoder.decode(DeckState.self, from: frame) {
                if !online {
                    timer?.cancel()
                    timer = Task { [weak self] in
                        while !Task.isCancelled {
                            guard !Task.isCancelled, let self else { return }
                            self.probeConnection()
                            try? await Task.sleep(for: .seconds(5))
                        }
                    }
                }
                let oldAdapter = activeAdapter
                state = snapshot
                if oldAdapter != activeAdapter { networkHistory = [] }
                let now = Date()
                if let sample = snapshot.networkAdapters?.sample, sample != previousNetworkSample {
                    previousNetworkSample = sample
                    if let rates = networkRates {
                        networkHistory.removeAll { now.timeIntervalSince($0.id) > 60 }
                        networkHistory.append(NetworkSample(id: now, rates: rates))
                    }
                }
                online = true
                status = "연결됨"
            } else if online, let ack = try? decoder.decode(Ack.self, from: frame) {
                if let ping, ack.pong == ping.id {
                    latency = (ProcessInfo.processInfo.systemUptime - ping.time) * 1000
                    self.ping = nil
                }
                if let apps = ack.apps { self.apps = apps }
                if let list = ack.processes { processes = list }
                if let token = ack.stopped { stopped = token }
                if let result = ack.controlStatus,
                   checkingMacControls && (ack.controlRequest == nil || ack.controlRequest == controlRequest) {
                    finishMacControlCheck(result)
                }
                if !ack.ok { actionError = ack.error ?? "실행 실패" }
            } else { return false }
            cursor = newline + 1
            frameStart = cursor
        }
        if cursor > start { pending = Data(pending[cursor...]) }
        return pending.count <= limit
    }

    func checkMacControls() {
        guard !checkingMacControls else { return }
        guard online, let connection else {
            actionError = "Mac이 연결되어 있지 않습니다. 상단에서 제어할 Mac을 선택하세요."
            return
        }
        let request = UUID().uuidString
        controlRequest = request
        checkingMacControls = true
        write(["action":"checkMacControls","id":request],to:connection)
        controlTimeout = Task { [weak self] in
            try? await Task.sleep(for:.seconds(13))
            guard !Task.isCancelled, let self, self.controlRequest == request else { return }
            self.finishMacControlCheck("Mac에서 권한 진단 응답을 받지 못했습니다. 연결된 Mac 이름과 그 Mac의 server.log를 확인하세요.")
        }
    }

    private func finishMacControlCheck(_ message: String) {
        controlTimeout?.cancel()
        controlTimeout = nil
        controlRequest = nil
        checkingMacControls = false
        actionError = message
    }

    private func probeConnection() {
        guard let connection, online else { return }
        if ping != nil { latency = nil }
        pingID &+= 1
        ping = (pingID, ProcessInfo.processInfo.systemUptime)
        write(["action": "ping", "id": pingID], to: connection)
    }

    func send(_ action: String, id: String? = nil, down: Bool? = nil, value: Int? = nil) {
        guard online, let socket = connection else { return }
        var body: [String:Any] = ["action": action]
        if let id { body["id"] = id }
        if let down { body["down"] = down }
        if let value { body["value"] = value }
        write(body, to: socket)
    }

    private func write(_ body: [String: Any], to socket: NWConnection) {
        guard var data = try? JSONSerialization.data(withJSONObject: body) else { return }
        data.append(10)
        socket.send(content: data, completion: .contentProcessed { [weak self, weak socket] error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                guard let self, let socket, self.connection === socket else { return }
                self.retry()
            }
        })
    }
}
