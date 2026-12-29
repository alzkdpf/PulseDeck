import SwiftUI
import UniformTypeIdentifiers

struct PairSheet: View {
    @EnvironmentObject var client: Client
    @Environment(\.dismiss) var dismiss
    @State private var picking = false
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
                    Text("내 Mac에서 발급한 .pulsedeck 파일을 iPad의 파일 앱에 저장하세요. Mac에 표시된 암호는 별도로 입력합니다.")
                    Button("연결 파일 선택", systemImage: "doc.badge.plus") { picking = true }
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
}
