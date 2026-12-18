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
