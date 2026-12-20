/// Who a stored sign-in is, as its provider reports it: a Codex account id, a Claude or Google account address, or a GitHub login.
public enum AccountIdentity: Sendable, Equatable {
    case codex(String)
    case claude(String)
    case agy(String)
    case copilot(String)
    case mistralVibe(String)
}
