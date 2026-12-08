//
//  SerialTaskQueue.swift
//  StudioSender
//
//  Runs async jobs one after another, never overlapping. Capture changes (start, stop, camera)
//  suspend while ScreenCaptureKit and AVFoundation work; without this, a quick iPad reconnect let
//  the old session's "stop" finish after the new session's "start" and the screen never came back.
//

@MainActor
final class SerialTaskQueue {
    private var tail: Task<Void, Never>?

    /// Runs `job` after every job enqueued before it has finished, and returns when `job` is done.
    func run(_ job: @escaping @MainActor () async -> Void) async {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            await job()
        }
        tail = task
        await task.value
    }
}
