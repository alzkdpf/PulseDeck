import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct PairSheet: View {
    @EnvironmentObject var client: Client
    @Environment(\.dismiss) var dismiss
    @State private var picking = false
    @State private var scanning = false
    @State private var profile: Pairing?
    @State private var password = ""
    @State private var error = ""
    @State private var editing: Host?
    @State private var ip = ""
    @State private var removing: Host?

    var body: some View {
        NavigationStack {
            Form {
                Section("연결 방식") {
                    Toggle("USB 케이블로 연결", isOn: $client.preferUSB)
                }
                Section("Mac 추가") {
                    Text("내 Mac 앱의 등록 QR을 스캔하세요. 연결 파일 방식으로 등록할 때는 Mac에 표시된 암호를 입력합니다.")
                    Button("연결 파일 선택", systemImage: "doc.badge.plus") { picking = true }
                    Button("Mac 등록 QR 스캔", systemImage: "qrcode.viewfinder") {
                        Task { await openScanner() }
                    }
                    if let profile {
                        Text(profile.name + " · " + (profile.host == Pairing.usbHost ? "USB" : profile.host))
                        Text("서버 인증서 SHA-256").font(.caption)
                        Text(profile.serverPin).font(.caption.monospaced()).textSelection(.enabled)
                        SecureField("인증서 암호", text: $password)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("이 iPad에 등록하고 연결") {
                            defer { password = "" }
                            if let message = client.pair(profile, password: password) { error = message }
                            else { dismiss() }
                        }.disabled(password.isEmpty)
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                if !client.hosts.isEmpty {
                    Section("등록한 Mac") {
                        ForEach(client.hosts) { host in
                            VStack(alignment: .leading, spacing: 10) {
                                Button(host.name + " · " + (host.ip == Pairing.usbHost ? "USB" : host.ip)) { client.select(host.id); dismiss() }
                                if editing?.id == host.id {
                                    TextField("사설 IPv4", text: $ip).keyboardType(.decimalPad)
                                        .textFieldStyle(.roundedBorder)
                                    Button("주소 저장 및 연결") {
                                        if let message = client.update(host.id, ip: ip) { error = message }
                                        else { dismiss() }
                                    }
                                } else {
                                    HStack {
                                        Button("주소 변경") { ip = host.ip == Pairing.usbHost ? "" : host.ip; editing = host; error = "" }
                                        Spacer()
                                        Button("잊기", role: .destructive) { removing = host }
                                    }
                                }
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle("Mac 연결 관리")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
                password = ""
                profile = nil
                error = ""
                do { profile = try Pairing.load(result.get()) }
                catch { self.error = "Mac에서 발급한 .pulsedeck 파일을 확인하세요." }
            }
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    EnrollmentScanner { payload in
                        scanning = false
                        password = ""
                        guard let payload, let data = EnrollmentQR.decode(payload) else {
                            profile = nil
                            error = "PulseDeck 등록 QR을 읽지 못했습니다."
                            return
                        }
                        if let ticket = try? JSONDecoder().decode(QRTicket.self, from: data),
                           ticket.profile.valid, !ticket.password.isEmpty {
                            profile = nil
                            guard ticket.pairBy > Date().timeIntervalSince1970 else {
                                error = "등록 QR이 만료되었습니다. Mac에서 새 QR을 만들어 주세요."
                                return
                            }
                            if let message = client.pair(ticket.profile, password: ticket.password, useProfileTransport: true) {
                                error = message
                            } else {
                                dismiss()
                            }
                        } else if let scanned = try? JSONDecoder().decode(Pairing.self, from: data), scanned.valid {
                            profile = scanned
                            error = ""
                        } else {
                            profile = nil
                            error = "PulseDeck 등록 QR을 읽지 못했습니다."
                        }
                    }
                    .navigationTitle("Mac 등록 QR")
                    .toolbar { Button("닫기") { scanning = false } }
                }
            }
            .alert("이 Mac을 잊을까요?", isPresented: Binding(get: { removing != nil },
                set: { if !$0 { removing = nil } }), presenting: removing) { host in
                    Button("잊기", role: .destructive) {
                        error = client.update(host.id, ip: nil) ?? ""
                        editing = nil
                    }
                    Button("취소", role: .cancel) {}
                } message: { host in
                    Text("\(host.name)의 인증서와 기기 등록 정보가 이 iPad에서 삭제됩니다. Mac에서도 기존 인증서를 폐기하세요. 다시 연결할 때는 새로 발급해야 합니다.")
                }
        }
    }

    @MainActor private func openScanner() async {
        if DataScannerViewController.isSupported {
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            if AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
               DataScannerViewController.isAvailable {
                scanning = true
                return
            }
        }
        error = "카메라를 사용할 수 없습니다. iPad 설정에서 카메라 접근을 허용하거나 Mac의 연결 파일을 사용하세요."
    }
}

private struct QRTicket: Decodable {
    let profile: Pairing
    let password: String
    let pairBy: TimeInterval
}

private struct EnrollmentScanner: UIViewControllerRepresentable {
    let completed: (String?) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .accurate)
        scanner.delegate = context.coordinator
        do { try scanner.startScanning() }
        catch { Task { @MainActor in completed(nil) } }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }
    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let completed: (String?) -> Void
        private var finished = false
        init(completed: @escaping (String?) -> Void) { self.completed = completed }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !finished else { return }
            for case .barcode(let barcode) in addedItems {
                guard let value = barcode.payloadStringValue, value.hasPrefix("PD1:") else { continue }
                finished = true
                scanner.stopScanning()
                completed(value)
                return
            }
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            guard !finished else { return }
            finished = true
            completed(nil)
        }
    }
}
