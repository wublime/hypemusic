import AuthenticationServices
import SwiftUI

/// Splash/landing screen shown when no JWT exists in the Keychain.
struct WelcomeView: View {
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @State private var isAuthenticating = false

    var body: some View {
        ZStack {
            palette.background(for: colorScheme).ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                VStack(spacing: 16) {
                    Image(systemName: "hand.tap.fill")
                        .font(.system(size: 64, weight: .bold))
                        .foregroundColor(palette.accent)

                    Text("tap in")
                        .font(.system(size: 56, weight: .black))
                        .foregroundColor(palette.primaryText(for: colorScheme))

                    Text("Rate albums. See what friends play.")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                }

                Spacer()

                VStack(spacing: 12) {
                    if let signInError = auth.signInError {
                        Text(signInError)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 8)
                    }

                    SignInWithAppleButton(.signIn) { request in
                        request.requestedScopes = [.email]
                    } onCompletion: { result in
                        switch result {
                        case .success(let authorization):
                            isAuthenticating = true
                            Task {
                                await auth.handleAppleAuthorization(authorization)
                                isAuthenticating = false
                            }
                        case .failure(let error):
                            auth.reportSignInFailure(error.localizedDescription)
                            print("Apple sign-in failed: \(error)")
                        }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 52)
                    .cornerRadius(12)
                    .disabled(isAuthenticating)

                    if GoogleSignInService.isConfigured {
                        Button {
                            isAuthenticating = true
                            Task {
                                await auth.signInWithGoogle()
                                isAuthenticating = false
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "g.circle.fill")
                                    .font(.system(size: 20, weight: .semibold))
                                Text("Continue with Google")
                                    .font(.system(size: 17, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .foregroundColor(palette.primaryText(for: colorScheme))
                            .background(palette.card(for: colorScheme))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(palette.secondaryText(for: colorScheme).opacity(0.35), lineWidth: 1)
                            )
                            .cornerRadius(12)
                        }
                        .disabled(isAuthenticating)
                    }

                    #if DEBUG
                    if APIConfig.isSimulator {
                        Button("Continue without Apple (dev)") {
                            isAuthenticating = true
                            Task {
                                await auth.devSignIn()
                                isAuthenticating = false
                            }
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .disabled(isAuthenticating)
                    }
                    #endif

                    Text("Sign in with Apple or Google to track releases, rate albums, and tap in with friends.")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 48)
            }

            if isAuthenticating {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(palette.accent)
                    .scaleEffect(1.4)
            }
        }
    }
}

#Preview {
    WelcomeView().environmentObject(AuthManager())
}
