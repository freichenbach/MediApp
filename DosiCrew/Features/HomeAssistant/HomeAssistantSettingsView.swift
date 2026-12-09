import SwiftUI

/// Where the webhook address is entered, and the one button that says whether
/// it works.
///
/// The test matters more than it looks: the usual failure is not a typo but a
/// web application firewall in front of Home Assistant that turns the message
/// away. Without a button here, that shows up as "the dashboard stays empty"
/// and takes an evening to find.
struct HomeAssistantSettingsView: View {

    @State private var webhook: String = ""
    @State private var baseURL: String = ""
    @State private var token: String = ""
    @State private var hasToken: Bool = false
    @State private var wasRefused: Bool = false
    @State private var isOn: Bool = false
    @State private var testing = false
    @State private var result: TestResult?
    /// The second half of the test, and the one that more often has something
    /// to say: sending needs no login, collecting does.
    @State private var probe: HomeAssistantBridge.Probe?

    private enum TestResult {
        case ok
        case failed(String)
    }

    private var address: URL? { HomeAssistantSettings.url(from: webhook) }

    var body: some View {
        Form {
            Section {
                TextField("https://…/api/webhook/…", text: $webhook, axis: .vertical)
                    .lineLimit(1...3)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.footnote.monospaced())
                    .onChange(of: webhook) { _, newValue in
                        HomeAssistantSettings.setWebhookText(newValue)
                        result = nil
                    }
            } header: {
                Text("Webhook address")
            } footer: {
                if webhook.isEmpty {
                    Text("In Home Assistant: create an automation with a webhook trigger, then copy the address it shows. It has to start with https.")
                } else if address == nil {
                    Label("That is not an https address.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else {
                    Text("Kept in the keychain of this iPhone, not in the settings file. Whoever has this address can write into your Home Assistant, so treat it like a password.")
                }
            }

            Section {
                Toggle("Send to Home Assistant", isOn: $isOn)
                    .disabled(address == nil)
                    .onChange(of: isOn) { _, newValue in
                        HomeAssistantSettings.isOn = newValue
                        if newValue { HomeAssistantBridge.shared.nudge() }
                    }

                Button {
                    runTest()
                } label: {
                    if testing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Sending…")
                        }
                    } else {
                        Label("Test the connection", systemImage: "arrow.up.circle")
                    }
                }
                .disabled(address == nil || testing)

                switch result {
                case .ok:
                    // Deliberately not "Home Assistant has it": a webhook
                    // answers 200 whether it acted on the message or threw it
                    // away — for instance because its trigger only counts on the
                    // home network. Claiming delivery here would be a lie the
                    // app cannot check.
                    Label("The address accepted it (200). Whether Home Assistant used it shows only in its own entities — a webhook answers 200 either way.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.footnote)
                case .failed(let message):
                    Label(message, systemImage: "xmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                case nil:
                    EmptyView()
                }

                switch probe {
                case .answered(let waiting):
                    Label("The way back works. Waiting commands: \(waiting).", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.footnote)
                case .refused(let code):
                    Label("The way back was turned away (\(code)) — that is the token, not the address.", systemImage: "xmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                case .unreachable:
                    Label("The way back could not be reached. Home Assistant may be restarting, or the firewall is turning this path away.", systemImage: "xmark.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                case .notConfigured:
                    Label("Only sending was tested — there is no address or token for the way back yet.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                        .font(.footnote)
                case nil:
                    EmptyView()
                }
            } footer: {
                Text("Sent when a dose is ticked off, when the app comes to the front and when a change arrives from the other iPhone. iOS does not let the app send while it is closed, so what Home Assistant shows is as fresh as the last time somebody used the app — and, if its webhook only counts on the home network, as fresh as the last time somebody used it there.")
            }

            Section {
                TextField("https://home-assistant.example", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.footnote.monospaced())
                    .onChange(of: baseURL) { _, newValue in
                        HomeAssistantSettings.setBaseURLText(newValue)
                        wasRefused = HomeAssistantSettings.collectionWasRefused
                    }

                SecureField(hasToken ? "Token stored — type to replace" : "Long-lived access token", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: token) { _, newValue in
                        HomeAssistantSettings.setToken(newValue)
                        hasToken = HomeAssistantSettings.hasToken
                        wasRefused = HomeAssistantSettings.collectionWasRefused
                        probe = nil
                    }

                if wasRefused {
                    Label("Home Assistant turned this token away. Collecting is off until you change the address or the token — asking again would count as another failed login there, and a few of those ban this connection for everybody at home.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                if hasToken {
                    Button("Remove the token", role: .destructive) {
                        HomeAssistantSettings.clearToken()
                        token = ""
                        hasToken = false
                    }
                }
            } header: {
                Text("Ticking off in Home Assistant")
            } footer: {
                Text("With these two, the app also collects what was ticked off on the wall display. The address is the one you open Home Assistant with; the token comes from your user profile there, under long-lived access tokens. Leave both empty and the app only sends.")
            }

            Section {
                Text("What goes across: the child's name, the medication, the amount and the time, and who ticked a dose off. That is health data about your child leaving iCloud for a server of your own — which is why this is off until you switch it on.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Please note")
            }
        }
        .navigationTitle("Home Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Read once rather than binding straight through: the field is
            // being typed into, and a keychain round trip per keystroke would
            // be both pointless and slow.
            if webhook.isEmpty { webhook = HomeAssistantSettings.webhookText }
            if baseURL.isEmpty { baseURL = HomeAssistantSettings.baseURLText }
            // The token itself is never read back into the field: a secret that
            // is on screen is a secret in every screenshot.
            hasToken = HomeAssistantSettings.hasToken
            wasRefused = HomeAssistantSettings.collectionWasRefused
            isOn = HomeAssistantSettings.isOn
        }
    }

    private func runTest() {
        guard let address else { return }
        testing = true
        result = nil
        probe = nil
        Task {
            let outcome = await HomeAssistantBridge.shared.sendNow(to: address)
            // Both directions, because they fail for entirely different
            // reasons: the webhook has no login, the way back is nothing but
            // one. Testing only the first would leave the half that actually
            // breaks untested.
            let probed = await HomeAssistantBridge.shared.probeCommands()
            await MainActor.run {
                testing = false
                switch outcome {
                case .sent: result = .ok
                case .notConfigured: result = .failed(String(localized: "No address yet."))
                case .failed(let message): result = .failed(message)
                }
                probe = probed
                wasRefused = HomeAssistantSettings.collectionWasRefused
            }
        }
    }
}
