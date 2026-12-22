/// Keeps the domain whole and makes a long local part fit the sign-in notice.
public func noticeEmail(_ email: String) -> String {
  let characters = Array(email.unicodeScalars)
  let limit = 28
  guard characters.count > limit else { return email }
  guard let at = characters.firstIndex(of: "@") else {
    return String(String.UnicodeScalarView(characters.prefix(limit - 1))) + "…"
  }
  let domain = characters[at...]
  let keep = min(max(0, at - 1), max(4, limit - domain.count - 1))
  return String(String.UnicodeScalarView(characters.prefix(keep))) + "…"
    + String(String.UnicodeScalarView(domain))
}
