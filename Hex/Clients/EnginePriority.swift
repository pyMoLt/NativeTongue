import HexCore

/// Runs engine work with the mode's priority: Low Energy as utility work, Max with high
/// priority, Balanced unchanged (the caller's priority). Cancellation is passed on.
enum EnginePriority {
  static func run<T: Sendable>(_ priority: PerformancePriority, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    let taskPriority: TaskPriority
    switch priority {
    case .normal: return try await body()
    case .low: taskPriority = .utility
    case .high: taskPriority = .high
    }
    let task = Task(priority: taskPriority, operation: body)
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
  }
}
