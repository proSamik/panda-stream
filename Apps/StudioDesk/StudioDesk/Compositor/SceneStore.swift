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

    private struct File: Codable {
        let version: Int
        let scenes: [StudioScene]
    }

    /// Saved scenes, or the built-in ones when nothing (or an older format) is saved.
    func load() -> [StudioScene] {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data),
              file.version == StudioScene.builtInVersion, !file.scenes.isEmpty else { return StudioScene.builtIn }
        return file.scenes
    }

    func save(_ scenes: [StudioScene]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(File(version: StudioScene.builtInVersion, scenes: scenes))
            .write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Where user images (e.g. a custom Be Right Back screen) are kept.
    var imagesDirectory: URL { url.deletingLastPathComponent().appending(path: "Images", directoryHint: .isDirectory) }
}
