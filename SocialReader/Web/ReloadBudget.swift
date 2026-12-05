/// How many times a page may be reloaded after its web content process dies, so a page that kills the process
/// every time can't loop forever. The count belongs to one load key; a different key starts again.
struct ReloadBudget {
    static let defaultLimit = 2

    let limit: Int
    private var key: String?
    private var used = 0

    init(limit: Int = ReloadBudget.defaultLimit) { self.limit = limit }

    /// True, and counts a reload, if `key` still has one left.
    mutating func consume(for key: String) -> Bool {
        if self.key != key { self.key = key; used = 0 }
        guard used < limit else { return false }
        used += 1
        return true
    }
}
