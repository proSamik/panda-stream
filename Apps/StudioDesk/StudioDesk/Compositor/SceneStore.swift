//
//  SceneStore.swift
//  StudioDesk
//
//  Saves and loads scenes as JSON in Application Support. Falls back to the
//  built-in scenes when nothing is saved or the file is unreadable.
//

import Foundation

nonisolated struct SceneStore: Sendable {
    let url: URL

    static var standard: SceneStore {
        let directory = URL.applicationSupportDirectory.appending(path: "StudioDesk", directoryHint: .isDirectory)
        return SceneStore(url: directory.appending(path: "scenes.json"))
    }

    func load() -> [StudioScene] {
        guard let data = try? Data(contentsOf: url),
              let scenes = try? JSONDecoder().decode([StudioScene].self, from: data),
              !scenes.isEmpty else { return StudioScene.builtIn }
        return scenes
    }

    func save(_ scenes: [StudioScene]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(scenes).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
