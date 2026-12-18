import Combine
import SwiftUI
import PokiCore
import PokiCompatAgent

@main
struct LessiOSApp: App {
    var body: some Scene {
        WindowGroup { TaskView() }
    }
}

@MainActor
final class TaskModel: ObservableObject {
    @Published var result = ""
    @Published var approval: Approval?
    @Published var handoff: Handoff?
    @Published private(set) var running = false
    private var work: Task<Void, Never>?
    private var phone: Phone?
    private var core: PokiCore?
    private var background = UIBackgroundTaskIdentifier.invalid

    func answer(_ allowed: Bool) {
        guard let approval else { return }
        core?.resolveApproval(id: approval.id, approved: allowed)
        self.approval = nil
    }

    func resume() {
        if let handoff { core?.handoffDone(id: handoff.id) }
        handoff = nil
    }

    func stop() {
        phone?.cancellation.cancel()
        work?.cancel()
        answer(false)
        result = "已停止。已发出的操作可能仍会完成。"
        endBackgroundTime()
    }

    private func endBackgroundTime() {
        if background != .invalid {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
    }

    private func observe(_ engine: PokiCore) async {
        for await event in engine.events {
            if Task.isCancelled { return }
            switch event {
            case .approvalRequested(let request): approval = request
            case .approvalEnded(let id, _): if approval?.id == id { approval = nil }
            case .handoffRequested: handoff = engine.handoff
            case .handoffEnded: handoff = nil
            case .toolStarted(let activity): result = activity.intent ?? activity.summary
            default: break
            }
        }
    }

    func run(_ prompt: String, endpoint: String, model: String, key: String, control: Bool) {
        guard !running else { return }
        running = true
        result = "正在准备…"
        let session = UUID().uuidString
        work = Task {
            var events: Task<Void, Never>?
            do {
                let agent = try CompatAgent(endpoint: endpoint, key: key, model: model)
                if control {
                    let device = Phone()
                    phone = device
                    let engine = try await device.connect()
                    try Task.checkCancellation()
                    core = engine
                    events = Task { await observe(engine) }
                    background = UIApplication.shared.beginBackgroundTask(withName: "Phone task") { [weak self] in
                        Task { @MainActor in self?.stop() }
                    }
                }
                result = "等待模型回复…"
                let text = try await agent.run(prompt, phone: control) { [self] name, args in
                    try Task.checkCancellation()
                    guard let core else { throw CompatAgent.Failure.unsupportedCall }
                    return await core.callTool(name, arguments: args, localSession: session)
                }
                try Task.checkCancellation()
                result = text
            } catch {
                if !Task.isCancelled {
                    switch error {
                    case CompatAgent.Failure.http(let code): result = "模型服务请求失败（HTTP \(code)）。请检查地址、密钥和模型。"
                    case CompatAgent.Failure.invalidEndpoint: result = "请填写完整的 HTTPS 对话地址。"
                    case CompatAgent.Failure.limit: result = "已达到单次任务的步骤上限，请核对手机当前状态。"
                    case is CompatAgent.Failure: result = "模型回复异常或操作重复，任务已停止。"
                    case _ where control && core == nil && !Phone.usesNative: result = "未连接到 WebDriverAgent，请先在手机上启动本地服务。"
                    default: result = error.localizedDescription
                    }
                }
            }
            events?.cancel()
            if let core {
                _ = await core.finishTask(switching: !Task.isCancelled, localSession: session)
            }
            await phone?.close()
            endBackgroundTime()
            phone = nil
            core = nil
            approval = nil
            handoff = nil
            work = nil
            running = false
        }
    }
}

struct TaskView: View {
    @StateObject private var task = TaskModel()
    @AppStorage("endpoint") private var endpoint = "https://api.openai.com/v1/chat/completions"
    @AppStorage("model") private var model = "gpt-4.1-mini"
    @State private var key = ""
    @State private var prompt = ""
    @State private var control = false
    @State private var settings = false

    var body: some View {
        NavigationView {
            Form {
                if let request = task.approval {
                    Section("等待你的确认") {
                        Text(request.app).font(.headline)
                        if let intent = request.intent { Text(intent) }
                        Text(request.summary)
                        Text(request.reason).foregroundColor(.secondary)
                        Button("允许这一步") { task.answer(true) }
                        Button("拒绝", role: .destructive) { task.answer(false) }
                    }
                } else if let handoff = task.handoff {
                    Section("请手动操作") {
                        Text(handoff.text)
                        Button("已完成") { task.resume() }
                    }
                }
                if !task.result.isEmpty {
                    Section(task.running ? "进度" : "结果") { Text(task.result).textSelection(.enabled) }
                }
                if task.running {
                    Button("停止任务", role: .destructive) { task.stop() }
                } else {
                    Section("新任务") {
                        TextEditor(text: $prompt).frame(minHeight: 96).accessibilityLabel("输入任务")
                        Toggle("允许操作这台 iPhone", isOn: $control)
                        if control {
                            Text(Phone.usesNative ? "需启用 UI 自动化并挂载开发者镜像。" : "需在手机上运行 WebDriverAgent（127.0.0.1:8100）。")
                            Text("运行时会把屏幕文字和截图发送到所选模型服务。需要确认时请返回这里。")
                                .font(.footnote).foregroundColor(.secondary)
                        }
                        Button(key.isEmpty ? "设置模型" : "开始") {
                            if key.isEmpty { settings = true }
                            else { task.run(prompt, endpoint: endpoint, model: model, key: key, control: control) }
                        }
                        .disabled(!key.isEmpty && (prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isEmpty))
                    }
                }
            }
            .navigationTitle("LessiOS")
            .toolbar { Button("模型") { settings = true }.disabled(task.running) }
            .sheet(isPresented: $settings) {
                NavigationView {
                    Form {
                        Section("兼容 OpenAI 的模型服务") {
                            TextField("完整对话地址", text: $endpoint).keyboardType(.URL)
                                .onChange(of: endpoint) { _ in key = "" }
                            TextField("模型名称", text: $model)
                            SecureField("API 密钥", text: $key)
                            Text("密钥只保留在本次运行中。操作手机需要支持工具调用和图像的模型。")
                                .font(.footnote).foregroundColor(.secondary)
                        }
                        .textInputAutocapitalization(.never).disableAutocorrection(true)
                    }
                    .navigationTitle("模型设置")
                    .toolbar { Button("完成") { settings = false } }
                }
            }
        }.navigationViewStyle(.stack)
    }
}
