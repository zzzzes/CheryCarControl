import Foundation
import CheryVehicleSDK

/// 车控票据落盘。SDK 会在任何控制请求发出前调用 `beforeSubmit`，
/// 这里写失败就必须抛错，让 SDK 中止发送。否则 App 被杀后再也查不到这条指令。
final class TicketStore: @unchecked Sendable {
    static let shared = TicketStore()

    private let lock = NSLock()
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? dir.appendingPathComponent("pending-tickets.json")
    }

    func all() -> [CommandTicket] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    func save(_ ticket: CommandTicket) throws {
        lock.lock(); defer { lock.unlock() }
        var items = read()
        let key = Self.key(ticket)
        if let index = items.firstIndex(where: { Self.key($0) == key }) {
            items[index] = ticket
        } else {
            items.append(ticket)
        }
        try write(items)
    }

    func remove(_ ticket: CommandTicket) {
        lock.lock(); defer { lock.unlock() }
        try? write(read().filter { Self.key($0) != Self.key(ticket) })
    }

    /// 当 DTSP/STSP 服务端返回真实 `seq`/`sendId` 后，用真实票据原子替换 `beforeSubmit` 阶段落盘的空 `seq` 占位记录。
    func replacePlaceholder(with ticket: CommandTicket) throws {
        lock.lock(); defer { lock.unlock() }
        var items = read().filter { item in
            !(item.seq.isEmpty && item.platform == ticket.platform && item.vin == ticket.vin)
        }
        let key = Self.key(ticket)
        if let index = items.firstIndex(where: { Self.key($0) == key }) {
            items[index] = ticket
        } else {
            items.append(ticket)
        }
        try write(items)
    }

    /// 同步拒单（服务明确拒绝且未产生真实回执编号）时，清理本次留下的空 `seq` 占位记录。
    func removePlaceholders(platform: Int, vin: String) {
        lock.lock(); defer { lock.unlock() }
        let filtered = read().filter { item in
            !(item.seq.isEmpty && item.platform == platform && item.vin == vin)
        }
        try? write(filtered)
    }

    private static func key(_ t: CommandTicket) -> String {
        "\(t.platform)|\(t.vin)|\(t.seq)|\(t.action)"
    }

    private func read() -> [CommandTicket] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([CommandTicket].self, from: data)) ?? []
    }

    private func write(_ items: [CommandTicket]) throws {
        let data = try JSONEncoder().encode(items)
        try data.write(to: fileURL, options: .atomic)
    }
}
