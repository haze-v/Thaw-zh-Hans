//
//  LaunchAtLoginSetting.swift
//  Project: Thaw
//
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import MenuBarModel
import Observation
import ServiceManagement

/// Keeps ServiceManagement's synchronous status query out of SwiftUI bindings.
@MainActor
@Observable
final class LaunchAtLoginSetting {
    private(set) var isEnabled = false
    private(set) var isLoaded = false
    private(set) var isUpdating = false
    private(set) var errorMessage: String?
    private(set) var requiresApproval = false

    @ObservationIgnored private var refreshGeneration = 0
    private let readStatus: @Sendable () async -> Bool
    private let writeStatus: @MainActor (Bool) async throws -> Void
    private let readApproval: @MainActor () -> Bool

    private static nonisolated let diagLog = DiagLog(category: "LaunchAtLoginSetting")

    init(
        readStatus: @escaping @Sendable () async -> Bool = { await LaunchAtLoginSetting.readSystemStatus() },
        writeStatus: @escaping @MainActor (Bool) async throws -> Void = LaunchAtLoginSetting.writeSystemStatus,
        readApproval: @escaping @MainActor () -> Bool = { SMAppService.mainApp.status == .requiresApproval }
    ) {
        self.readStatus = readStatus
        self.writeStatus = writeStatus
        self.readApproval = readApproval
    }

    func refresh() async {
        guard !isUpdating, !Task.isCancelled else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        let enabled = await readStatus()
        guard !Task.isCancelled, generation == refreshGeneration else { return }
        isEnabled = enabled
        requiresApproval = readApproval()
        isLoaded = true
    }

    func setEnabled(_ enabled: Bool) async {
        guard isLoaded, !isUpdating, !Task.isCancelled else { return }
        refreshGeneration += 1
        isUpdating = true
        defer { isUpdating = false }
        errorMessage = nil
        do {
            try await writeStatus(enabled)
        } catch {
            errorMessage = error.localizedDescription
            Self.diagLog.error("Failed to change launch at login: \(error.localizedDescription)")
        }
        // Registration can fail or require approval. Display the system's answer,
        // even if the user left the pane while this explicit change was pending.
        isEnabled = await readStatus()
        requiresApproval = readApproval()
    }

    /// 旧版本或签名变更后可显式修复，等待注销完成才重新注册。
    func repair() async {
        guard isLoaded, !isUpdating else { return }
        await setEnabled(false)
        guard errorMessage == nil else { return }
        await setEnabled(true)
    }

    /// 普通开关不反复注销已启用的服务，注销失败也不再吞掉错误。
    private static func writeSystemStatus(_ enabled: Bool) async throws {
        let service = SMAppService.mainApp
        if enabled {
            guard service.status != .enabled, service.status != .requiresApproval else { return }
            try service.register()
        } else if service.status != .notRegistered, service.status != .notFound {
            try await service.unregister()
        }
    }

    @concurrent
    private static nonisolated func readSystemStatus() async -> Bool {
        SMAppService.mainApp.status == .enabled
    }
}
