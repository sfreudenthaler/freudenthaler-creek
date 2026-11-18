import SwiftUI

/// Port of LoginScreen.kt: server URL, username, password and "Allow invalid certificates".
/// tvOS opens its own keyboard on select, and offers to type on a nearby iPhone.
struct LoginScreen: View {
    let app: AppModel
    let onSignedIn: () -> Void

    // ponytail: the "login*" defaults let UI tests prefill the form through launch arguments.
    @State private var url = UserDefaults.standard.string(forKey: "loginServer") ?? "https://"
    @State private var user = UserDefaults.standard.string(forKey: "loginUser") ?? ""
    @State private var pass = UserDefaults.standard.string(forKey: "loginPass") ?? ""
    @State private var insecure = false
    @State private var busy = false
    @State private var error: String?
    @FocusState private var signInFocused: Bool

    var body: some View {
        HStack(spacing: 96) {
            VStack(alignment: .leading, spacing: 24) {
                Text("BonairTV").font(.system(size: 88, weight: .bold)).foregroundStyle(Theme.primary)
                Text("Sign in to your Xtream Codes server.").font(Theme.title3).foregroundStyle(Theme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 20) {
                field("Server URL") {
                    TextField("Server URL", text: $url)
                    #if os(tvOS)
                        .keyboardType(.URL).textContentType(.URL)
                    #endif
                }
                field("Username") {
                    TextField("Username", text: $user).textContentType(.username)
                }
                field("Password") {
                    SecureField("Password", text: $pass).textContentType(.password)
                }
                Toggle("Allow invalid certificates", isOn: $insecure)
                    .onChange(of: insecure) { _, on in app.setInsecureTLS(on) }
                if insecure {
                    Text("Certificate checks are off. Only use this for servers you trust.")
                        .font(Theme.callout)
                        .foregroundStyle(Theme.error)
                }
                if let error {
                    Text(error).font(Theme.callout).foregroundStyle(Theme.error)
                }
                Button(busy ? "Signing in…" : "Sign in", action: signIn)
                    .disabled(busy)
                    .focused($signInFocused)
            }
            .frame(width: 880)
        }
        .padding(.horizontal, 112)
        .onAppear { insecure = app.store.insecureTLS }
        // A disabled button drops focus; put it back once the attempt fails.
        .onChange(of: busy) { _, b in if !b && error != nil { signInFocused = true } }
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Theme.callout).foregroundStyle(Theme.onSurfaceVariant)
            content().autocorrectionDisabled()
            #if os(tvOS)
                .textInputAutocapitalization(.never)
            #endif
        }
    }

    private func signIn() {
        if busy { return }
        let host = url.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "^https?://", with: "", options: .regularExpression)
        let name = user.trimmingCharacters(in: .whitespaces)
        if host.isEmpty || name.isEmpty || pass.isEmpty {
            error = "Enter the server URL, username and password."
            return
        }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await app.signIn(Account(server: normalizeServer(url), username: name, password: pass))
                onSignedIn()
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
