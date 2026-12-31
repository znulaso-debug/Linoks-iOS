import SwiftUI
import WebKit

@main
struct LinoksApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}

enum AppLang: String, CaseIterable {
    case uk = "УКР"
    case ru = "РУС"
    case en = "ENG"
}

class WebViewModel: ObservableObject {
    @Published var urlString: String = "https://google.com"
    @Published var answerText: String? = nil
    @Published var isLoading: Bool = false
    weak var webView: WKWebView?

    func loadUrl() {
        var text = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return }
        if !text.hasPrefix("http://") && !text.hasPrefix("https://") {
            if text.contains(".") && !text.contains(" ") {
                text = "https://" + text
            } else {
                let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
                text = "https://google.com" + query
            }
        }
        if let url = URL(string: text) {
            webView?.load(URLRequest(url: url))
        }
    }

    func solveCurrentScreen(apiKey: String, lang: AppLang) {
        guard let wv = webView, !isLoading else { return }
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanKey.isEmpty {
            showAnswer(lang == .uk ? "Вставте API-ключ!" : (lang == .ru ? "Вставьте API-ключ!" : "Insert API key!"))
            return
        }

        isLoading = true
        answerText = nil

        let config = WKSnapshotConfiguration()
        wv.takeSnapshot(with: config) { [weak self] image, error in
            guard let self = self else { return }
            guard let img = image, let jpegData = img.jpegData(compressionQuality: 0.8) else {
                DispatchQueue.main.async {
                    self.isLoading = false
                    self.showAnswer("Snapshot error")
                }
                return
            }

            let base64Img = jpegData.base64EncodedString()
            self.sendToGemini(base64Img: base64Img, apiKey: cleanKey, lang: lang)
        }
    }

    private func sendToGemini(base64Img: String, apiKey: String, lang: AppLang) {
        let host = "generativelanguage" + ".googleapis" + ".com"
        let urlStr = "https://\(host)/v1beta/models/gemini-3.5-flash-lite:generateContent?key=\(apiKey)"
        guard let url = URL(string: urlStr) else {
            DispatchQueue.main.async { self.isLoading = false }
            return
        }

        let langInstruction: String
        switch lang {
        case .uk: langInstruction = "Відповідай українською мовою."
        case .ru: langInstruction = "Отвечай на русском языке."
        case .en: langInstruction = "Answer in English."
        }

        let prompt = "Уважно прочитай завдання на скріншоті. Дай відповідь суворо за правилами без пояснень: " +
            "1) Якщо це тест із варіантами — перепиши ТОЧНО ту саму літеру (не замінюй A, B, C, D на А, Б, В, Г і навпаки!) у форматі 'Буква - Текст варіанту з екрану'. " +
            "2) Якщо це математичний приклад або задача — напиши тільки кінцеве число або результат. " +
            "3) Якщо це відкрите питання — напиши тільки точну коротку відповідь. \(langInstruction)"

        let payload: [String: Any] = [
            "contents": [[
                "parts": [
                    ["text": prompt],
                    ["inline_data": ["mime_type": "image/jpeg", "data": base64Img]]
                ]
            ]],
            "generationConfig": ["temperature": 0.1]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isLoading = false
                if let error = error {
                    self.showAnswer("Error: \(error.localizedDescription)")
                    return
                }
                guard let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.showAnswer("Invalid response")
                    return
                }
                if let errObj = json["error"] as? [String: Any],
                   let msg = errObj["message"] as? String {
                    self.showAnswer("API Error: \(msg)")
                    return
                }
                if let candidates = json["candidates"] as? [[String: Any]],
                   let content = candidates.first?["content"] as? [String: Any],
                   let parts = content["parts"] as? [[String: Any]],
                   let text = parts.first?["text"] as? String {
                    self.showAnswer(text.trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    self.showAnswer("No answer")
                }
            }
        }.resume()
    }

    func showAnswer(_ text: String) {
        self.answerText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            if self?.answerText == text {
                self?.answerText = nil
            }
        }
    }
}

struct WebViewWrapper: UIViewRepresentable {
    @ObservedObject var vm: WebViewModel

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = context.coordinator
        vm.webView = wv
        if let url = URL(string: vm.urlString) {
            wv.load(URLRequest(url: url))
        }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(vm: vm) }

    class Coordinator: NSObject, WKNavigationDelegate {
        var vm: WebViewModel
        init(vm: WebViewModel) { self.vm = vm }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let current = webView.url?.absoluteString {
                vm.urlString = current
            }
        }
    }
}

struct ContentView: View {
    @AppStorage("api_key") private var apiKey: String = ""
    @AppStorage("app_lang") private var langRaw: String = AppLang.uk.rawValue
    @State private var isBrowserActive: Bool = false
    @StateObject private var vm = WebViewModel()

    private var lang: AppLang {
        get { AppLang(rawValue: langRaw) ?? .uk }
        set { langRaw = newValue.rawValue }
    }

    var body: some View {
        ZStack {
            Color(red: 0.02, green: 0.02, blue: 0.03).ignoresSafeArea()

            if isBrowserActive {
                browserScreen
            } else {
                homeScreen
            }
        }
    }

    private var homeScreen: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    HStack(spacing: 8) {
                        Text("🎄 Linoks")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(.white)
                        Text("iOS 1.3")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(red: 0.51, green: 0.79, blue: 0.58))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(red: 0.51, green: 0.79, blue: 0.58).opacity(0.18))
                            .cornerRadius(8)
                    }
                    Spacer()
                    Button(action: cycleLanguage) {
                        Text(lang.rawValue)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(12)
                    }
                }

                HStack {
                    Text(giftText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(red: 0.51, green: 0.79, blue: 0.58))
                    Spacer()
                }

                VStack(spacing: 14) {
                    Button(action: {
                        if apiKey.trimmingCharacters(in: .whitespaces).isEmpty { return }
                        isBrowserActive = true
                    }) {
                        ZStack {
                            Circle()
                                .fill(LinearGradient(colors: [Color.blue, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 86, height: 86)
                            Text("✦")
                                .font(.system(size: 36))
                                .foregroundColor(.white)
                        }
                    }

                    Text(startTitle)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)

                    Text(startSubtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .background(Color.white.opacity(0.06))
.cornerRadius(24)
VStack(alignment: .leading, spacing: 12) {
Text("API Key Gemini")
.font(.system(size: 15, weight: .bold))
.foregroundColor(.white)
TextField("AQ.Ab8RN6... / AIzaSy...", text: $apiKey)
.padding(13)
.background(Color.black.opacity(0.45))
.cornerRadius(14)
.foregroundColor(.white)
.autocapitalization(.none)
.disableAutocorrection(true)
Button(action: {
let host = "aistudio.google" + ".com"
if let url = URL(string: "https://(host)/apikey") {
UIApplication.shared.open(url)
}
}) {
Text(getKeyText)
.font(.system(size: 13, weight: .bold))
.foregroundColor(Color(red: 0.54, green: 0.71, blue: 0.97))
.frame(maxWidth: .infinity)
.padding(.vertical, 11)
.background(Color.blue.opacity(0.18))
.cornerRadius(12)
}
}
.padding(18)
.background(Color.white.opacity(0.06))
.cornerRadius(22)
}
.padding(20)
}
}
private var browserScreen: some View {
ZStack(alignment: .top) {
VStack(spacing: 0) {
HStack(spacing: 8) {
Button(action: { isBrowserActive = false }) {
Image(systemName: "house.fill")
.foregroundColor(.white)
.padding(8)
.background(Color.white.opacity(0.12))
.cornerRadius(10)
}
Button(action: { vm.webView?.goBack() }) {
Image(systemName: "chevron.left")
.foregroundColor(.white)
.padding(8)
.background(Color.white.opacity(0.12))
.cornerRadius(10)
}
TextField("URL...", text: $vm.urlString, onCommit: { vm.loadUrl() })
.font(.system(size: 13))
.padding(.horizontal, 10)
.padding(.vertical, 7)
.background(Color.white.opacity(0.1))
.cornerRadius(10)
.foregroundColor(.white)
.autocapitalization(.none)
.disableAutocorrection(true)
Button(action: { vm.loadUrl() }) {
Image(systemName: "arrow.clockwise")
.foregroundColor(.white)
.padding(8)
.background(Color.white.opacity(0.12))
.cornerRadius(10)
}
}
.padding(.horizontal, 10)
.padding(.vertical, 8)
.background(Color(red: 0.07, green: 0.08, blue: 0.12))
ZStack(alignment: .bottomTrailing) {
WebViewWrapper(vm: vm)
// Товста новорічна бічна лінія-кнопка справа знизу
Button(action: {
vm.solveCurrentScreen(apiKey: apiKey, lang: lang)
}) {
ZStack {
RoundedRectangle(cornerRadius: 10)
.fill(
LinearGradient(
colors: vm.isLoading
? [Color.blue, Color.purple]
: [Color.red, Color.green, Color.yellow, Color.cyan],
startPoint: .top,
endPoint: .bottom
)
)
.frame(width: 14, height: 84)
.shadow(color: .white.opacity(0.45), radius: 6)
if vm.isLoading {
ProgressView()
.progressViewStyle(CircularProgressViewStyle(tint: .white))
.scaleEffect(0.65)
}
}
.padding(.trailing, 4)
.padding(.bottom, 70)
}
}
}
if let answer = vm.answerText {
Text(answer)
.font(.system(size: 16, weight: .bold))
.foregroundColor(.white)
.padding(.horizontal, 20)
.padding(.vertical, 14)
.background(Color(red: 0.07, green: 0.07, blue: 0.1).opacity(0.95))
.overlay(
RoundedRectangle(cornerRadius: 18)
.stroke(Color.blue.opacity(0.6), lineWidth: 1.5)
)
.cornerRadius(18)
.padding(.top, 56)
.padding(.horizontal, 16)
.onTapGesture { vm.answerText = nil }
}
}
}
private func cycleLanguage() {
let all = AppLang.allCases
if let idx = all.firstIndex(of: lang) {
let next = all[(idx + 1) % all.count]
langRaw = next.rawValue
}
}
private var giftText: String {
switch lang {
case .uk: return "❄️ З Новим Роком! Безкоштовний безліміт"
case .ru: return "❄️ С Новым Годом! Бесплатный безлимит"
case .en: return "❄️ Happy New Year! Free Unlimited"
}
}
private var startTitle: String {
switch lang {
case .uk: return "Відкрити браузер для тестів"
case .ru: return "Открыть браузер для тестов"
case .en: return "Open Test Browser"
}
}
private var startSubtitle: String {
switch lang {
case .uk: return "Фокус вкладки не злітає. Натискайте на кольорову лінію справа для відповіді."
case .ru: return "Фокус вкладки не слетает. Нажимайте на цветную линию справа для ответа."
case .en: return "Tab focus stays active. Tap the colorful side bar for instant answers."
}
}
private var getKeyText: String {
switch lang {
case .uk: return "⚡ Створити безкоштовний ключ (в 1 клік) →"
case .ru: return "⚡ Создать бесплатный ключ (в 1 клик) →"
case .en: return "⚡ Get Free API Key (1 click) →"
}
}
}
