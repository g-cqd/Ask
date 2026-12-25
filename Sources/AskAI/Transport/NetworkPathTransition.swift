/// What changed between two consecutive ``NetworkPathSnapshot`` observations.
public enum NetworkPathTransition: Sendable, Equatable {
    /// No connection-breaking route change occurred.
    case unchanged
    /// The system lost its usable network route (satisfied → unsatisfied).
    case lost
    /// A usable network route returned after being offline (unsatisfied → satisfied).
    case restored
    /// The primary network interface changed while online (e.g. Wi-Fi switch or VPN toggle).
    case switched(from: String, to: String)
}
