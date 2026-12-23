// GarminLoginView.swift
// In-app Garmin Connect sign-in & MFA sheet, plus the compact banner shown
// when live mode has no connected Garmin account. No Terminal needed.

import SwiftUI
import AppKit

/// Amber banner prompting the user to connect a Garmin account.
struct GarminConnectBanner: View {
    let title: String
    let message: String
    var actionTitle: String = "Connect"
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.gvAmber)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Text(message)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.gvMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(actionTitle, action: action)
                .buttonStyle(.borderedProminent)
                .tint(.gvGreen)
                .foregroundStyle(Color.gvInk)
                .controlSize(.small)
        }
        .padding(11)
        .background(Color.gvAmber.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.gvAmber.opacity(0.30), lineWidth: 1)
        )
    }
}

/// Sheet that collects Garmin email/password, then an MFA code when Garmin asks for one.
struct GarminLoginView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var mfaCode = ""
    @State private var loginId: String?
    @State private var account: GarminStatusResponse?
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var infoText: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case email, password, mfa
    }

    private var needsMfa: Bool { loginId != nil }

    private var titleText: String {
        if needsMfa { return "Garmin Verification" }
        return account?.hasTokens == true ? "Reconnect Garmin" : "Connect Garmin"
    }

    private var subtitleText: String {
        if needsMfa { return "Garmin requires a verification code for this sign-in." }
        if let account, account.hasTokens {
            if let savedEmail = account.email, !savedEmail.isEmpty {
                return "Currently connected as \(savedEmail)."
            }
            return "A Garmin session is already saved. Sign in again to replace it."
        }
        return "Use the same email and password you use at connect.garmin.com."
    }

    private var primaryTitle: String {
        if isWorking { return needsMfa ? "Verifying…" : "Connecting…" }
        if needsMfa { return "Verify & Connect" }
        return account?.hasTokens == true ? "Reconnect" : "Connect"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if let reason = store.garminLoginReason, !reason.isEmpty, !needsMfa {
                infoBox(reason, systemImage: "info.circle.fill", tint: .gvAmber)
            }
            if let infoText {
                infoBox(infoText, systemImage: "checkmark.circle.fill", tint: .gvGreen)
            }

            if needsMfa {
                mfaFields
            } else {
                credentialFields
            }

            if let errorText {
                infoBox(errorText, systemImage: "exclamationmark.triangle.fill", tint: .gvRose)
            }

            buttonRow
            footerNote
        }
        .padding(20)
        .frame(width: 450)
        .background(Color.gvBackground)
        .preferredColorScheme(.dark)
        .task { await prefill() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.gvGreen.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: needsMfa ? "lock.shield.fill" : "person.crop.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.gvGreen)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(titleText)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.gvText)
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.gvMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Fields

    private var credentialFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            fieldLabel("GARMIN EMAIL")
            TextField("you@example.com", text: $email)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Color.gvText)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(fieldBackground)
                .focused($focusedField, equals: .email)
                .onSubmit { focusedField = .password }
                .disabled(isWorking)

            fieldLabel("GARMIN PASSWORD")
            SecureField("Password", text: $password)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Color.gvText)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(fieldBackground)
                .focused($focusedField, equals: .password)
                .onSubmit { connect() }
                .disabled(isWorking)
        }
    }

    private var mfaFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            fieldLabel("VERIFICATION CODE")
            TextField("123456", text: $mfaCode)
                .textFieldStyle(.plain)
                .font(.system(size: 19, weight: .semibold, design: .monospaced))
                .tracking(3)
                .foregroundStyle(Color.gvText)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(fieldBackground)
                .focused($focusedField, equals: .mfa)
                .onSubmit { verifyMfa() }
                .disabled(isWorking)
            Text("Check your authenticator app, SMS or email for the code Garmin just requested.")
                .font(.system(size: 11))
                .foregroundStyle(Color.gvMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(Color.gvMuted)
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(Color.black.opacity(0.28))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.gvBorder, lineWidth: 1)
            )
    }

    private func infoBox(_ text: String, systemImage: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(tint == .gvRose ? Color(red: 1.0, green: 0.84, blue: 0.87) : Color.gvText.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tint.opacity(0.28), lineWidth: 1)
        )
    }

    private var buttonRow: some View {
        HStack(spacing: 8) {
            if needsMfa {
                Button("Start over") { startOver() }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
            }
            Spacer(minLength: 0)
            Button("Cancel") { cancel() }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                .disabled(isWorking)
            Button {
                if needsMfa { verifyMfa() } else { connect() }
            } label: {
                HStack(spacing: 6) {
                    if isWorking {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(Color.gvInk)
                    }
                    Text(primaryTitle)
                        .font(.system(size: 12, weight: .bold))
                }
                .frame(minWidth: 108)
            }
            .buttonStyle(.borderedProminent)
            .tint(.gvGreen)
            .foregroundStyle(Color.gvInk)
            .keyboardShortcut(.defaultAction)
            .disabled(isWorking)
        }
    }

    private var footerNote: some View {
        Text("Your password goes only to your Garmin Vitals server at \(store.baseURLString) to sign in to Garmin Connect, and is never saved. Garmin then keeps a private session token on the server so future syncs run automatically.")
            .font(.system(size: 10))
            .foregroundStyle(Color.gvMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    @MainActor
    private func prefill() async {
        if let status = await store.fetchGarminStatus() {
            account = status
            if email.isEmpty, let saved = status.email, !saved.isEmpty {
                email = saved
            }
        }
        if !needsMfa {
            focusedField = email.isEmpty ? .email : .password
        }
    }

    private func connect() {
        guard !isWorking else { return }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedEmail.contains("@"), !password.isEmpty else {
            errorText = "Enter your Garmin email and password."
            return
        }
        errorText = nil
        infoText = nil
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                let response = try await store.beginGarminLogin(email: trimmedEmail, password: password)
                if response.status == "mfa_required", let id = response.loginId {
                    loginId = id
                    password = ""
                    mfaCode = ""
                    errorText = nil
                    infoText = response.message
                    focusedField = .mfa
                } else {
                    await store.garminLoginSucceeded()
                }
            } catch {
                errorText = friendlyMessage(error)
            }
        }
    }

    private func verifyMfa() {
        guard !isWorking, let loginId else { return }
        let code = mfaCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else {
            errorText = "Enter the verification code from Garmin."
            return
        }
        errorText = nil
        infoText = nil
        isWorking = true
        Task { @MainActor in
            defer { isWorking = false }
            do {
                _ = try await store.submitGarminMfa(loginId: loginId, code: code)
                await store.garminLoginSucceeded()
            } catch {
                let message = friendlyMessage(error)
                errorText = message
                mfaCode = ""
                let needsRestart =
                    message.localizedCaseInsensitiveContains("verification session expired")
                    || message.localizedCaseInsensitiveContains("already used")
                    || message.localizedCaseInsensitiveContains("sign in again")
                if needsRestart {
                    self.loginId = nil
                    focusedField = .password
                    infoText = "Enter your Garmin password again to start a new verification session."
                } else {
                    focusedField = .mfa
                }
            }
        }
    }

    private func startOver() {
        guard !isWorking else { return }
        loginId = nil
        mfaCode = ""
        errorText = nil
        infoText = nil
        focusedField = email.isEmpty ? .email : .password
    }

    private func cancel() {
        guard !isWorking else { return }
        store.cancelGarminLogin()
    }

    private func friendlyMessage(_ error: Error) -> String {
        if let apiError = error as? APIError {
            return apiError.friendlyMessage
        }
        return error.localizedDescription
    }
}
