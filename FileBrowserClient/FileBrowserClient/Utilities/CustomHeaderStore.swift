//
//  CustomHeaderStore.swift
//  FileBrowserClient
//
//  Created by Vignesh Rao on 12/14/25.
//

import Foundation

/// A single custom header key/value pair sent on every egress request during the session.
struct CustomHeader: Identifiable, Codable, Equatable {
    let id: UUID
    var key: String
    var value: String

    init(key: String, value: String) {
        self.id = UUID()
        self.key = key
        self.value = value
    }
}

/// Session-wide, in-memory store for custom headers, persisted to UserDefaults so they survive
/// app restarts and are applied to every egress request for the lifetime of the session.
final class CustomHeaderStore {
    static let shared = CustomHeaderStore()

    private static let defaultsKey = "customHeaders"
    private let lock = NSLock()

    /// Returns a snapshot of the currently active headers (key/value pairs).
    var headers: [CustomHeader] {
        lock.lock()
        defer { lock.unlock() }
        return _headers
    }

    private var _headers: [CustomHeader] = [] {
        didSet {
            persist()
        }
    }

    private let userDefaults: UserDefaults

    private init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        load()
    }

    /// Replaces the entire header list (e.g. after editing in settings).
    func set(_ headers: [CustomHeader]) {
        lock.lock()
        defer { lock.unlock() }
        _headers = headers
    }

    /// Returns the headers as `[RequestHeader]`, ready to hand to `Request.prepare()`.
    func asRequestHeaders() -> [RequestHeader] {
        lock.lock()
        defer { lock.unlock() }
        return _headers.map { RequestHeader(key: $0.key, value: $0.value) }
    }

    /// Merges custom headers into a dictionary of extra headers, returning a new dictionary.
    /// Callers keep final say on which header wins on collision (usually X-Auth / Tus headers).
    func merged(into extras: [String: String] = [:]) -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        var result = extras
        for header in _headers {
            result[header.key] = header.value
        }
        return result
    }

    // MARK: - Persistence

    private func persist() {
        guard let data = try? JSONEncoder().encode(_headers) else { return }
        userDefaults.set(data, forKey: Self.defaultsKey)
    }

    private func load() {
        guard let data = userDefaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([CustomHeader].self, from: data) else { return }
        _headers = decoded
    }
}
