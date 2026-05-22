import GoogleSignIn
import UIKit

enum GoogleSignInError: LocalizedError, Equatable {
    case notConfigured
    case noPresenter
    case missingToken
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Google sign-in is not configured. Set GoogleClientID in Info.plist."
        case .noPresenter:
            return "Could not present Google sign-in."
        case .missingToken:
            return "Google did not return a sign-in token. Try again."
        case .cancelled:
            return "Google sign-in was cancelled."
        }
    }
}

enum GoogleSignInService {
    static var isConfigured: Bool {
        !APIConfig.googleClientID.isEmpty
    }

    static func configure() {
        guard isConfigured else { return }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: APIConfig.googleClientID)
    }

    @MainActor
    static func signIn() async throws -> (idToken: String, email: String?) {
        guard isConfigured else { throw GoogleSignInError.notConfigured }
        guard let presenter = rootViewController() else {
            throw GoogleSignInError.noPresenter
        }
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            guard let idToken = result.user.idToken?.tokenString else {
                throw GoogleSignInError.missingToken
            }
            return (idToken, result.user.profile?.email)
        } catch let error as GIDSignInError where error.code == .canceled {
            throw GoogleSignInError.cancelled
        }
    }

    @MainActor
    private static func rootViewController() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    }
}
