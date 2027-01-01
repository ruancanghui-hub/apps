import Foundation

/// Operator-only App Review fields. Keep them separate from StoreListing,
/// GitHub material, Codex prompts and public creative exports.
struct ShippingSubmission: Codable, Equatable, Sendable {
    static let defaultLanguage = "English (U.S.)"

    var appleID = ""
    var primaryLanguage = defaultLanguage
    var subcategories = ""
    var minimumOS = ""
    var signIn = ""
    var lastName = ""
    var firstName = ""
    var email = ""
    var phone = ""
    var reviewNotesZH = ""
    var ageRating = ""
    var privacy = ""
    var agreements = ""
    var release = ""
    var commerce = ""

    var hasContact: Bool {
        !lastName.trimmed.isEmpty && !firstName.trimmed.isEmpty && !email.trimmed.isEmpty && !phone.trimmed.isEmpty
    }

    var fields: [String] {
        [appleID, primaryLanguage, subcategories, minimumOS, signIn, lastName, firstName, email, phone,
         reviewNotesZH, ageRating, privacy, agreements, release, commerce]
    }

    static func unsafe(_ text: String) -> Bool {
        StoreListing.privateText(text) || StoreListing.privateText(text.replacingOccurrences(of: "｜", with: "="))
    }

    func validate() throws {
        guard !fields.contains(where: Self.unsafe),
              [appleID, primaryLanguage, subcategories, minimumOS, lastName, firstName, email, phone].allSatisfy({
                  $0.rangeOfCharacter(from: .controlCharacters) == nil
              }) else { throw PromoFailure("请移除审核资料中的凭据、私有文件路径或单行字段内的换行。") }
        guard ["", "Yes", "No"].contains(signIn) else { throw PromoFailure("请核对是否需要登录。") }
        if !email.isEmpty, email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) == nil {
            throw PromoFailure("请核对审核联系邮箱。")
        }
        if !phone.isEmpty, phone.range(of: #"^\+[1-9][0-9 ()-]{5,23}$"#, options: .regularExpression) == nil {
            throw PromoFailure("请填写带国际区号的审核联系电话。")
        }
    }
}
