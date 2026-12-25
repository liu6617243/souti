import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import UIKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var bankSummary = "未导入题库"
    @State private var bankUpdated = "-"
    @State private var notifStatus = "未请求"
    @State private var showImporter = false
    @State private var threshold: Double = AppSettings.threshold
    @State private var serverOn = false
    @State private var serverPort: UInt16 = 0
    @State private var toast = ""
    @State private var exportItem: ExportItem?
    @State private var showLastRun = false
    @State private var lastRunText = ""

    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private var importTypes: [UTType] {
        var t: [UTType] = [.data]
        if let x = UTType(filenameExtension: "xlsx") { t.append(x) }
        return t
    }

    private var serverAddresses: [String] {
        guard serverPort != 0 else { return [] }
        return LocalNetwork.ipv4Addresses().map { "http://\($0):\(serverPort)" }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("题库（上传后全量替换）") {
                    LabeledContent("状态", value: bankSummary)
                    LabeledContent("更新时间", value: bankUpdated)
                    Button("选择文件导入（.xlsx）") { showImporter = true }
                    Button("导出题库（.xlsx）") { doExport() }
                    if !toast.isEmpty {
                        Text(toast).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("临时上传（同网络浏览器）") {
                    Toggle("开启上传服务", isOn: Binding(get: { serverOn }, set: { v in toggleServer(v) }))
                    if serverOn {
                        if serverAddresses.isEmpty {
                            Text("未检测到局域网地址：请确认手机已连接 Wi-Fi，然后关闭再开启本开关。手机本机上传请用上面的「选择文件导入」。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(serverAddresses, id: \.self) { addr in
                                HStack {
                                    Text(addr).font(.system(.footnote, design: .monospaced))
                                    Spacer()
                                    Button("复制") { UIPasteboard.general.string = addr }
                                }
                            }
                            Text("手机和电脑在同一 Wi-Fi 下，用浏览器打开上面的地址，选择 .xlsx 文件点「上传并全量替换」。上传成功后旧题库被整体替换，失败则保留原题库。上传时保持本 App 在前台，用完可关闭本服务。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section("通知") {
                    LabeledContent("权限", value: notifStatus)
                    Button("请求通知权限") {
                        Task {
                            let ok = await Notifier.requestAuth()
                            await MainActor.run { notifStatus = ok ? "已开启" : "未开启" }
                        }
                    }
                }
                Section("匹配") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(format: "相似度阈值：%.2f", threshold))
                        Slider(value: $threshold, in: 0.30...0.80, step: 0.05)
                    }
                }
                Section("上次识别") {
                    Button("查看上次识别的文字") {
                        lastRunText = LastRun.text.isEmpty ? "暂无记录" : LastRun.text
                        showLastRun = true
                    }
                    Button("复制上次识别结果") {
                        UIPasteboard.general.string = LastRun.text.isEmpty ? "" : LastRun.text
                        toast = LastRun.text.isEmpty ? "暂无记录" : "已复制，可粘贴到聊天里发我"
                    }
                }
                Section("关于") {
                    LabeledContent("版本", value: appVersion)
                }
                Section("使用方式") {
                    Text("1. 导入题库：点「选择文件导入」选手机「文件」里的题库.xlsx；或在电脑/手机浏览器打开本页显示的局域网地址，上传文件并全量替换。\n2. 快捷指令新建：添加「截屏」→ 添加「OCR 搜题」（本 App）→ 把截屏输出填入「截图」参数。\n3. 设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下 → 选该快捷指令。\n4. 答题时轻点背面两下，顶部横幅显示答案，当前页面不动。")
                        .font(.footnote)
                }
            }
            .navigationTitle("搜题")
            .onAppear {
                refreshBank()
                BankServer.shared.onStateChange = { running, port in
                    DispatchQueue.main.async {
                        serverOn = running
                        serverPort = port
                    }
                }
                Task { await refreshNotif() }
            }
            .onChange(of: threshold) { v in AppSettings.threshold = v }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    refreshBank()
                    BackgroundKeeper.shared.end()
                } else if phase == .background && serverOn {
                    BackgroundKeeper.shared.begin()
                }
            }
            .onReceive(timer) { _ in
                if serverOn { refreshBank() }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: importTypes) { result in
                switch result {
                case .success(let url): doImport(url)
                case .failure(let e): toast = "导入失败：\(e.localizedDescription)"
                }
            }
            .sheet(item: $exportItem) { item in
                ActivityView(activityItems: [item.url])
            }
            .sheet(isPresented: $showLastRun) {
                NavigationStack {
                    SelectableTextView(text: lastRunText)
                        .navigationTitle("上次识别")
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("关闭") { showLastRun = false }
                            }
                        }
                        .task(id: showLastRun) {
                            guard showLastRun else { return }
                            await Task.yield()
                            let t = LastRun.text
                            lastRunText = t.isEmpty ? "暂无记录" : t
                        }
                }
            }
        }
    }

    private func toggleServer(_ on: Bool) {
        if on { BankServer.shared.start() } else { BankServer.shared.stop() }
    }

    private func refreshBank() {
        let store = BankStore.shared
        store.reloadIfNeeded()
        if let m = store.meta {
            bankSummary = "共 \(m.count) 题｜单选 \(m.single)｜多选 \(m.multiple)｜判断 \(m.judge)"
            bankUpdated = ContentView.dateFormatter.string(from: m.updatedAt)
        } else {
            bankSummary = "未导入题库"
            bankUpdated = "-"
        }
    }

    @MainActor
    private func refreshNotif() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        switch s.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            notifStatus = "已开启"
        case .denied:
            notifStatus = "已拒绝（去系统设置开启）"
        default:
            notifStatus = "未请求"
        }
    }

    private func doImport(_ url: URL) {
        do {
            let meta = try BankStore.shared.importFile(url: url)
            toast = "已全量替换：\(meta.count) 题（\(url.lastPathComponent)）"
            refreshBank()
        } catch {
            toast = "导入失败：\(error.localizedDescription)"
        }
    }

    private func doExport() {
        do {
            let url = try BankStore.shared.exportXLSXFile()
            exportItem = ExportItem(url: url)
        } catch {
            toast = "导出失败：\(error.localizedDescription)"
        }
    }
}

struct ExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = true
        tv.alwaysBounceVertical = true
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        tv.font = UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        tv.text = text
        tv.textColor = .label
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
    }
}
