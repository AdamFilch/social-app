@MainActor
func giveUp(after limit: Duration, on operation: @escaping @MainActor () async -> Void) async {
    let (done, finish) = AsyncStream.makeStream(of: Void.self)
    let work = Task {
        await operation()
        finish.finish()
    }
    let timer = Task {
        try? await Task.sleep(for: limit)
        finish.finish()
    }
    for await _ in done {}
    work.cancel()
    timer.cancel()
}
