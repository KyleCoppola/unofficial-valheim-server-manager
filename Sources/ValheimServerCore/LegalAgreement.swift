import CryptoKit
import Foundation

public struct LegalDocument: Equatable, Sendable, Identifiable {
    public var title: String
    public var filename: String
    public var text: String
    public var id: String { filename }
}

public struct LegalAgreement: Sendable {
    public let documents: [LegalDocument]
    public let version: String
    public static let receiptKey = "legalAgreementAcceptance"

    public init(directory: URL) throws {
        let names = [("Software license", "LICENSE.txt"), ("Use terms", "USE_TERMS.md"),
                     ("Privacy and third parties", "PRIVACY_AND_THIRD_PARTIES.md")]
        documents = try names.map { title, filename in
            let text = try String(contentsOf: directory.appendingPathComponent(filename), encoding: .utf8)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgreementError.missingDocuments }
            return LegalDocument(title: title, filename: filename, text: text)
        }
        var content = Data("UVSM-agreement-v1\0".utf8)
        for document in documents {
            content.append(Data(document.filename.utf8)); content.append(0)
            content.append(Data(document.text.utf8)); content.append(0)
        }
        version = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
    }

    public func isAccepted(in defaults: UserDefaults) -> Bool {
        guard let receipt = defaults.dictionary(forKey: Self.receiptKey),
              receipt["version"] as? String == version,
              receipt["acceptedAt"] is Date else { return false }
        return true
    }

    public func accept(in defaults: UserDefaults, at date: Date = Date()) {
        defaults.set(["version": version, "acceptedAt": date], forKey: Self.receiptKey)
    }

    public enum AgreementError: Error { case missingDocuments }
}
