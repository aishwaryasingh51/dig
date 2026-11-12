import SwiftUI
import DigKit

/// Where a person grants administrator access, inside dig.
///
/// With Touch ID for sudo on, the password is optional: left empty, macOS shows
/// its own Touch ID dialog when the work starts. Without it, the password is
/// required. Either way it is used once, for one run, and never stored.
struct AdminPasswordField: View {
    @Binding var password: String
    var onSubmit: () -> Void = {}
    private let touchID = AdminAccess.touchIDForSudo()

    var body: some View {
        LabeledContent("Administrator password") {
            SecureField(touchID ? "Optional with Touch ID" : "Required", text: $password)
                .textContentType(.password)
                .onSubmit(onSubmit)
                .frame(maxWidth: 220)
        }
        .help(touchID
              ? "Leave empty and macOS asks for Touch ID. The password is used once and not stored."
              : "Used once for this run and not stored.")
    }

    /// Whether what has been typed is enough to start.
    static func isSufficient(_ password: String) -> Bool {
        !password.isEmpty || AdminAccess.touchIDForSudo()
    }
}

/// A short sheet that asks for administrator access before one action.
struct AdminAccessSheet: View {
    let title: String
    let message: String
    let actionTitle: String
    var destructive = false
    let onCancel: () -> Void
    let onConfirm: (String) -> Void
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label {
                Text(title).font(.title3.weight(.semibold))
            } icon: {
                Image(systemName: "lock.shield").foregroundStyle(.secondary)
            }
            .accessibilityAddTraits(.isHeader)
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            AdminPasswordField(password: $password, onSubmit: confirm)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(actionTitle, role: destructive ? .destructive : nil, action: confirm)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!AdminPasswordField.isSufficient(password))
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 460)
    }

    private func confirm() {
        guard AdminPasswordField.isSufficient(password) else { return }
        let entered = password
        password = ""
        onConfirm(entered)
    }
}
