import ServiceManagement

enum LoginItem {
    enum Change: Equatable {
        case register, unregister, openSettings
    }

    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static func change(from status: SMAppService.Status) -> Change {
        switch status {
        case .enabled: return .unregister
        case .requiresApproval: return .openSettings
        default: return .register
        }
    }

    static func toggle() throws {
        switch change(from: status) {
        case .register: try SMAppService.mainApp.register()
        case .unregister: try SMAppService.mainApp.unregister()
        case .openSettings: SMAppService.openSystemSettingsLoginItems()
        }
    }

}
