//
//  MainActorCallback.swift
//  StudioDesk
//
//  Media and network queues report back through these: the handler runs on the main
//  actor and the owner is held weakly, so a background session never keeps a model alive.
//

import Foundation

nonisolated final class WeakReference<Object: AnyObject>: @unchecked Sendable {
    weak var object: Object?
    init(_ object: Object) { self.object = object }
}

/// A `@Sendable` callback that hops to the main actor and calls `apply` if `owner` still exists.
nonisolated func mainActorCallback<Owner: AnyObject, Value: Sendable>(
    _ owner: Owner, _ apply: @escaping @MainActor (Owner, Value) -> Void
) -> @Sendable (Value) -> Void {
    let reference = WeakReference(owner)
    return { value in
        Task { @MainActor in
            if let owner = reference.object { apply(owner, value) }
        }
    }
}
