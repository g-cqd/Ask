internal import Network

/// A lightweight snapshot of the system's active network route used to detect interface switches
/// and offline/online transitions without false positives on unchanged path callbacks.
public struct NetworkPathSnapshot: Sendable, Equatable {
    public let isSatisfied: Bool
    public let primaryInterface: String?
    public let interfaceSummary: String

    public init(isSatisfied: Bool, primaryInterface: String?, interfaceSummary: String? = nil) {
        self.isSatisfied = isSatisfied
        self.primaryInterface = primaryInterface
        self.interfaceSummary = interfaceSummary ?? primaryInterface ?? (isSatisfied ? "network" : "offline")
    }

    static func from(_ path: NWPath) -> Self {
        let satisfied = path.status == .satisfied
        let names = path.availableInterfaces.map(\.name)
        let primary = names.first
        let summary = primary ?? (satisfied ? "network" : "offline")
        return Self(isSatisfied: satisfied, primaryInterface: primary, interfaceSummary: summary)
    }
}
