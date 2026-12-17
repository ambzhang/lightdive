import Foundation
import Security
import CoreGraphics

struct Problem: LocalizedError {
    let message: String
    let site:String
    init(_ message:String,file:String=#fileID,line:Int=#line) {
        self.message=message;site=String(file.split(separator:"/").last ?? "unknown")+"#"+String(line)
    }
    var errorDescription: String? { message }
}
extension String {
    var trim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func clipped(_ max: Int) -> String { count > max ? String(prefix(max)) + "…" : self }
}
func tick() -> Double { ProcessInfo.processInfo.systemUptime }
func millis(_ from: Double) -> Int { max(0, Int((tick() - from) * 1000)) }

#if TRANSPORT_FIXTURES
enum Provider: String, Codable, CaseIterable, Identifiable {
    case responses, chat, claude, gemini, ollama
    var id: String { rawValue }
    var name: String {
        switch self {
        case .responses: return "OpenAI · Responses"
        case .chat: return "OpenAI 兼容 · Chat Completions"
        case .claude: return "Anthropic · Messages"
        case .gemini: return "Gemini · 原生接口"
        case .ollama: return "Ollama · 本机"
        }
    }
    var base: String {
        switch self {
        case .chat, .responses: return "https://api.openai.com/v1"
        case .claude: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .ollama: return "http://127.0.0.1:11434/v1"
        }
    }
    var example: String {
        switch self {
        case .responses, .chat: return "gpt-4.1-mini"
        case .claude: return "claude-sonnet-4-6"
        case .gemini: return "gemini-2.5-flash"
        case .ollama: return "qwen2.5vl:7b"
        }
    }
}
struct Profile: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var provider: Provider
    var base: String
    var model: String
    var stream = true
    var approved = false
    var local: Bool { Self.loopback(URL(string: base.trim)?.host) }
    static func loopback(_ host: String?) -> Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host?.lowercased() ?? "")
    }
    var host: String { URL(string: base.trim)?.host ?? "未设置" }
    init(_ p: Provider) {
        title = p.name.components(separatedBy: " · ").first!
        provider = p
        base = p.base
        model = ""
    }
    var display: String { title.trim.isEmpty ? model : title.trim }
    func endpoint() throws -> URL {
        var raw = base.trim
        while raw.hasSuffix("/") { raw.removeLast() }
        guard !raw.isEmpty, let u = URL(string: raw), let host = u.host, !host.isEmpty,
              u.user == nil, u.password == nil, u.query == nil, u.fragment == nil,
              u.scheme == "https" || (u.scheme == "http" && Self.loopback(host)) else {
            throw Problem("请填写 HTTPS 接口根地址。HTTP 仅限本机，不要在地址中加入密钥或参数。")
        }
        guard !model.trim.isEmpty, model.count <= 180, !model.contains(where: { $0.isNewline }) else {
            throw Problem("请填写有效的模型 ID。")
        }
        switch provider {
        case .gemini:
            let mid = model.trim.hasPrefix("models/") ? String(model.trim.dropFirst(7)) : model.trim
            guard mid.range(of: "^[a-zA-Z0-9._-]+$", options:.regularExpression) != nil else { throw Problem("Gemini 模型 ID 格式不正确。") }
            let path = stream ? ":streamGenerateContent?alt=sse" : ":generateContent"
            guard let url = URL(string: raw + "/models/" + mid + path) else { throw Problem("无法构建 Gemini 地址。") }
            return url
        default:
            let tail = provider == .claude ? "/messages" : (provider == .responses ? "/responses" : "/chat/completions")
            return raw.hasSuffix(tail) ? u : u.appendingPathComponent(String(tail.dropFirst()))
        }
    }
}
enum Vault {
    private static func base(_ id: UUID) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"app.lightcue.mac.apikey",
         kSecAttrAccount as String:id.uuidString,
         kSecAttrSynchronizable as String:false]
    }
    static func read(_ id: UUID) throws -> String {
        var q = base(id); q[kSecReturnData as String] = true
        var value: CFTypeRef?
        let rc = SecItemCopyMatching(q as CFDictionary, &value)
        if rc == errSecItemNotFound { return "" }
        guard rc == errSecSuccess, let data = value as? Data, let key = String(data:data,encoding:.utf8) else {
            throw Problem("无法读取钥匙串（\(rc)），请允许 lightdive 访问该模型的密钥。")
        }
        return key
    }
    static func write(_ key: String, id: UUID) throws {
        var q = base(id)
        var rc: OSStatus
        if key.isEmpty {
            rc = SecItemDelete(q as CFDictionary)
            if rc == errSecItemNotFound { return }
        } else {
            let changes = [kSecValueData as String:Data(key.utf8)]
            rc = SecItemUpdate(q as CFDictionary,changes as CFDictionary)
            if rc == errSecItemNotFound {
                q[kSecValueData as String] = Data(key.utf8)
                q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                rc = SecItemAdd(q as CFDictionary, nil)
            }
        }
        guard rc == errSecSuccess else { throw Problem("钥匙串写入失败（\(rc)）。请检查系统权限。") }
    }
}
#endif
enum Kind: String, Codable, CaseIterable {
    case answer, done, ask, point, box, arrow, note, click, doubleClick, rightClick, move, drag, scroll, type, key, open, wait
    var marking: Bool { [.point,.box,.arrow,.note].contains(self) }
    var acts: Bool { [.click,.doubleClick,.rightClick,.move,.drag,.scroll,.type,.key,.open].contains(self) }
    var positioned: Bool { marking || [.click,.doubleClick,.rightClick,.move,.drag,.scroll].contains(self) }
    var label: String {
        switch self {
        case .click: return "单击"
        case .doubleClick: return "双击"
        case .rightClick: return "右键"
        case .move: return "移动鼠标"
        case .drag: return "拖动"
        case .scroll: return "滚动"
        case .key: return "按键"
        case .type: return "输入"
        case .open: return "打开应用"
        case .point: return "指向"
        case .box: return "框选"
        case .arrow: return "箭头"
        case .note: return "标注"
        case .wait: return "等待"
        default: return "回复"
        }
    }
}
struct Action: Codable, Equatable {
    var action: Kind
    var text: String? = nil
    var x: Double? = nil, y: Double? = nil, x2: Double? = nil, y2: Double? = nil
    var value: String? = nil
    var dy: Int? = nil
    var summary: String {
        var info = text?.trim ?? ""
        if action == .scroll { info = (dy ?? 0) > 0 ? "向下 \((dy ?? 0).magnitude) 像素" : "向上 \((dy ?? 0).magnitude) 像素" }
        if [.key,.type,.open].contains(action) { info = "「" + (value ?? "").clipped(160) + "」" + (info.isEmpty ? "" : " · " + info) }
        return action.label + (info.isEmpty ? "" : " · " + info)
    }
    func point(_ frame: CGRect, end: Bool = false) -> CGPoint {
        let ax = end ? x2 : x, ay = end ? y2 : y
        return CGPoint(x: frame.minX + min(frame.width-1,frame.width * CGFloat(ax ?? 500)/1000),
                       y: frame.minY + min(frame.height-1,frame.height * CGFloat(ay ?? 500)/1000))
    }
    func validate() throws {
        if action.positioned {
            var coords = [x,y]
            if [.box,.arrow,.drag].contains(action) { coords += [x2,y2] }
            guard coords.allSatisfy({ $0.map({$0.isFinite && $0 >= 0 && $0 <= 1000}) == true }) else {
                throw Problem("坐标缺失或超出窗口范围。")
            }
        }
        switch action {
        case .key:
            guard let value,KeyStroke.parse(value) != nil else { throw Problem("没认出这个按键组合。") }
        case .type:
            guard let v=value,!v.isEmpty else {throw Problem("没有要输入的文字。")}
        case .open:
            guard let v=value?.trim,!v.isEmpty else {throw Problem("缺少应用名。")}
        case .scroll:
            guard let n=dy,n != 0 else {throw Problem("请指定滚动距离。")}
        case .answer,.done,.ask:
            guard !(text ?? "").trim.isEmpty else { throw Problem("模型没有返回可显示的文字。") }
        default: break
        }
    }
    static func messaging(_ input:String)->Bool {
        let s=input.lowercased()
        return ["发消息","发个消息","发一条","发条","发给","发信息","发邮件","发私信","回复","发送","send","message","reply"].contains {s.contains($0)}
            || (s.contains("给") && s.contains("发"))
    }
    static func parse(_ input: String) throws -> Action {
        var s = input.trim
        guard !s.isEmpty else { throw Problem("没有收到可读的回答。请检查模型或关闭流式输出。") }
        if s.hasPrefix("```"),s.hasSuffix("```"),let nl = s.firstIndex(of:"\n") {
            s = String(s[s.index(after:nl)...].dropLast(3)).trim
        }
        guard s.hasPrefix("{") else { return Action(action:.answer,text:s) }
        let a: Action
        do { a = try JSONDecoder().decode(Action.self,from:Data(s.utf8)) }
        catch { throw Problem("模型返回的动作格式不正确，未执行。请重试或切换模型。") }
        try a.validate()
        return a
    }
}
struct Timing: Identifiable {
    let id = UUID()
    var date = Date()
    var route = ""
    var modelID:UUID? = nil
    var capture = 0
    var imageKB = 0
    var first = 0
    var inference = 0
    var total = 0
}
struct Turn { var user: String; var assistant: String }
struct ContextPacket {
    var instructions: String
    var request: String
    var image: Data?
    var test = false
}
