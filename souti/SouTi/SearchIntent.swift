import AppIntents
import UserNotifications
import UIKit

enum Notifier {
    static func requestAuth() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    static func post(title: String, body: String) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.interruptionLevel = .timeSensitive
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        do { try await center.add(req) } catch { }
    }
}

struct SearchIntent: AppIntent {
    static var title: LocalizedStringResource = "OCR 搜题"
    static var description = IntentDescription("对截图做 OCR 并在本地题库中匹配，用通知横幅显示答案")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "截图", inputConnectionBehavior: .connectToPreviousIntentResult)
    var imageBase64: String?

    func perform() async throws -> some IntentResult {
        var decoded: UIImage?
        if let raw = imageBase64?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            var s = raw
            if let r = s.range(of: "base64,") { s = String(s[r.upperBound...]) }
            if let d = Data(base64Encoded: s, options: .ignoreUnknownCharacters) {
                decoded = UIImage(data: d)
            }
        }
        guard let ui = decoded else {
            await Notifier.post(title: "截图无法解析", body: "请把「截屏」输出经「Base64 编码」接入本动作的「截图」参数")
            return .result()
        }
        let lines = (try? await OCRService.recognize(image: ui)) ?? []
        let query = Matcher.parse(lines: lines)
        if query.stemNorm.isEmpty && query.optionNorms.isEmpty {
            await Notifier.post(title: "未识别到题目", body: "截图里没有可用文字")
            return .result()
        }
        guard let index = BankStore.shared.index, !index.questions.isEmpty else {
            await Notifier.post(title: "题库为空", body: "请先打开「搜题」导入题库")
            return .result()
        }
        let threshold = AppSettings.threshold
        let outcome = index.search(query, threshold: threshold)
        let ocrTexts = lines.map { $0.text }
        if let top = outcome.results.first {
            LastRun.save(ocrLines: ocrTexts, stem: query.stemRaw, options: query.options, best: Matcher.format(top), score: outcome.bestScore)
            await Notifier.post(title: Matcher.notificationTitle(top), body: Matcher.notificationBody(top))
            return .result()
        }
        LastRun.save(ocrLines: ocrTexts, stem: query.stemRaw, options: query.options, best: "未匹配到题目", score: outcome.bestScore)
        await Notifier.post(title: "未匹配到题目", body: "最高分 \(String(format: "%.2f", outcome.bestScore))")
        return .result()
    }
}
