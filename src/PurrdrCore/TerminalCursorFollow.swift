/// 來源持有尺寸的寬畫面要不要捲到游標。
public struct TerminalCursorFollow: Sendable, Equatable {
    public struct Target: Sendable, Equatable {
        public var column: Int
        public var row: Int
        public var width: Double
        public var height: Double

        public init(column: Int, row: Int, width: Double, height: Double) {
            (self.column, self.row, self.width, self.height) = (column, row, width, height)
        }
    }

    private var revealed: Target?
    private var isPaused = false

    public init() {}

    /// 使用者自己平移了畫面:之後不拉回游標。
    public mutating func userPanned() { isPaused = true }

    /// 打字或貼上:恢復跟隨,游標沒動也捲回去。
    public mutating func userTyped() {
        isPaused = false
        revealed = nil
    }

    /// 這次要不要捲到 `target`(游標或可視範圍變了才捲)。
    public mutating func shouldReveal(_ target: Target) -> Bool {
        guard !isPaused, target != revealed else { return false }
        revealed = target
        return true
    }
}
