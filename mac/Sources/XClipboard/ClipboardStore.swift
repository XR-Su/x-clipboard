import AppKit
import Foundation

struct DisplayItem: Identifiable {
    let id: String
    let text: String
    let createdAt: String
}

@MainActor final class ClipboardStore: ObservableObject {
    static let defaultEndpoint = "https://106.54.229.16/clipboard-sync"
    static let defaultWeb = "https://xr-su.github.io/x-clipboard/"
    @Published var token: String = ""
    @Published var endpoint: String
    @Published var webURL: String
    @Published var items: [DisplayItem] = []
    @Published var pendingCount = 0
    @Published var status = "尚未连接"
    @Published var online = false
    @Published var working = false
    @Published var error: String?
    private var cache = SpaceCache()
    private var syncing = false
    private let defaults = UserDefaults.standard

    init() {
        endpoint = UserDefaults.standard.string(forKey: "clipboard.endpoint") ?? Self.defaultEndpoint
        webURL = UserDefaults.standard.string(forKey: "clipboard.webURL") ?? Self.defaultWeb
        if let saved = TokenKeychain.load(), ClipboardProtocol.validToken(saved) {
            token = saved
            cache = loadCache(saved)
            updateDisplay()
        }
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.sync()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }
    private func loadCache(_ token: String) -> SpaceCache {
        guard let data = defaults.data(forKey: "clipboard.cache." + ClipboardProtocol.cacheID(token)), let saved = try? JSONDecoder().decode(SpaceCache.self, from: data) else { return SpaceCache() }
        return saved
    }
    private func persist() {
        guard !token.isEmpty, let data = try? JSONEncoder().encode(cache) else { return }
        defaults.set(data, forKey: "clipboard.cache." + ClipboardProtocol.cacheID(token))
    }
    func saveSettings() throws {
        _ = try ClipboardProtocol.validatedURL(endpoint)
        _ = try ClipboardProtocol.validatedURL(webURL)
        defaults.set(endpoint, forKey: "clipboard.endpoint")
        defaults.set(webURL, forKey: "clipboard.webURL")
    }
    private func activate(_ next: String) throws {
        try TokenKeychain.save(next)
        token = next
        cache = loadCache(next)
        updateDisplay()
    }
    func createSpace() async {
        guard !working else { return }
        working = true; defer { working = false }
        do {
            try saveSettings()
            let next = try ClipboardProtocol.generateToken()
            _ = try await ClipboardProtocol.request(endpoint: endpoint, token: next, body: ["action": "create"])
            try activate(next)
            online = true; status = "已连接"; error = nil
            await sync()
        } catch { self.error = error.localizedDescription }
    }
    func joinSpace(_ value: String) async {
        guard !working else { return }
        working = true; defer { working = false }
        do {
            try saveSettings()
            let next = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ClipboardProtocol.validToken(next) else { throw ClipboardError.invalidToken }
            _ = try await ClipboardProtocol.request(endpoint: endpoint, token: next, body: ["action": "pull"])
            try activate(next)
            online = true; status = "已连接"; error = nil
            await sync()
        } catch { self.error = error.localizedDescription }
    }
    func add(_ text: String) {
        guard !token.isEmpty else { error = "请先创建或加入空间。"; return }
        do {
            error = nil
            let data = try ClipboardProtocol.encrypt(text, token: token)
            cache.pending.append(PendingOperation(action: "add", operationId: UUID().uuidString, id: UUID().uuidString, data: data, createdAt: ISO8601DateFormatter().string(from: Date())))
            persist(); updateDisplay(); Task { await sync() }
        } catch { self.error = error.localizedDescription }
    }
    func delete(_ id: String) {
        cache.pending.append(PendingOperation(action: "delete", operationId: UUID().uuidString, id: id, data: nil, createdAt: nil))
        persist(); updateDisplay(); Task { await sync() }
    }
    func clear() {
        cache.pending.append(PendingOperation(action: "clear", operationId: UUID().uuidString, id: nil, data: nil, createdAt: nil))
        persist(); updateDisplay(); Task { await sync() }
    }
    private func apply(_ operations: [PendingOperation], to initial: [ClipboardItem]) -> [ClipboardItem] {
        var shown = initial
        for op in operations {
            if op.action == "add", let id = op.id, let data = op.data, let date = op.createdAt {
                shown.removeAll { $0.id == id }
                shown.insert(ClipboardItem(id: id, data: data, createdAt: date), at: 0)
            } else if op.action == "delete" { shown.removeAll { $0.id == op.id } }
            else if op.action == "clear" { shown.removeAll() }
            shown = Array(shown.prefix(20))
        }
        return shown
    }
    private func updateDisplay() {
        let shown = apply(cache.pending, to: cache.items)
        items = shown.map { DisplayItem(id: $0.id, text: (try? ClipboardProtocol.decrypt($0.data, token: token)) ?? "无法解密这条内容", createdAt: $0.createdAt) }
        pendingCount = cache.pending.count
    }
    func sync() async {
        guard !syncing && !token.isEmpty else { return }
        syncing = true
        let currentToken = token
        let currentEndpoint = endpoint
        defer { syncing = false }
        do {
            while token == currentToken && !cache.pending.isEmpty {
                let op = cache.pending[0]
                var body = ["action": op.action, "operationId": op.operationId]
                if let id = op.id { body["id"] = id }
                if let data = op.data { body["data"] = data }
                _ = try await ClipboardProtocol.request(endpoint: currentEndpoint, token: currentToken, body: body)
                guard token == currentToken else { return }
                if cache.pending.first?.operationId == op.operationId {
                    cache.items = apply([op], to: cache.items)
                    cache.pending.removeFirst(); persist(); updateDisplay()
                }
            }
            guard token == currentToken else { return }
            let result = try await ClipboardProtocol.request(endpoint: currentEndpoint, token: currentToken, body: ["action": "pull"])
            guard token == currentToken, let remote = result.items else { return }
            cache.items = remote; persist(); updateDisplay(); online = true; status = "已同步"; error = nil
        } catch {
            guard token == currentToken else { return }
            online = false
            status = cache.pending.isEmpty ? "连接失败" : "等待同步 · \(cache.pending.count) 项"
        }
    }
    func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    func pasteAndAdd() { if let text = NSPasteboard.general.string(forType: .string) { add(text) } else { error = "剪贴板中没有文字。" } }
    var pairingURL: URL? {
        guard !token.isEmpty, var components = URLComponents(string: webURL), (try? ClipboardProtocol.validatedURL(webURL)) != nil else { return nil }
        var fragment = URLComponents()
        fragment.queryItems = [URLQueryItem(name: "token", value: token), URLQueryItem(name: "api", value: endpoint)]
        components.percentEncodedFragment = fragment.percentEncodedQuery
        return components.url
    }
}
