import CoreData
import Foundation
import os

/// Where the webhook lives and whether it is switched on.
///
/// The address is a credential — whoever has it can write into that Home
/// Assistant — so it goes to the keychain, not into the settings plist. The
/// switch itself is no secret and stays in `UserDefaults`.
enum HomeAssistantSettings {

    static let enabledKey = "homeAssistantEnabled"
    private static let webhookKey = "homeAssistantWebhook"

    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var webhookText: String {
        SecretStore.string(for: webhookKey) ?? ""
    }

    static func setWebhookText(_ text: String) {
        SecretStore.set(text, for: webhookKey)
    }

    /// The stored address, if it is one we are willing to send to.
    ///
    /// HTTPS only. Home Assistant behind a reverse proxy has a real
    /// certificate, and an app that quietly accepted plain HTTP would be
    /// sending a child's medication plan across the network in the clear.
    static var webhookURL: URL? {
        url(from: webhookText)
    }

    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }

    static var isActive: Bool { isOn && webhookURL != nil }

    // MARK: - The way back

    private static let baseURLKey = "homeAssistantBaseURL"
    private static let tokenKey = "homeAssistantToken"

    /// The address of Home Assistant itself, without a path — the same one the
    /// browser uses. Separate from the webhook because the webhook can only be
    /// written to, never read from.
    static var baseURLText: String {
        SecretStore.string(for: baseURLKey) ?? ""
    }

    static func setBaseURLText(_ text: String) {
        SecretStore.set(text, for: baseURLKey)
        collectionWasRefused = false
    }

    static var hasToken: Bool { SecretStore.string(for: tokenKey) != nil }

    /// An empty value never clears a stored token: a field that looks empty
    /// because it was never filled in would otherwise wipe the token every time
    /// the screen is opened.
    static func setToken(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        SecretStore.set(trimmed, for: tokenKey)
        collectionWasRefused = false
    }

    static func clearToken() {
        SecretStore.set(nil, for: tokenKey)
    }

    static var token: String? { SecretStore.string(for: tokenKey) }

    /// Only the scheme, the host and the port — whatever path somebody pasted
    /// is dropped.
    ///
    /// The field asks for "the address you open Home Assistant with", and that
    /// is routinely copied out of the browser's address bar, where it carries
    /// `/lovelace/0` or similar. Appending the API path to that would produce a
    /// nonsensical address, and Home Assistant would answer 404 — which reads
    /// like "the integration is not installed" and sends somebody looking in
    /// the wrong place entirely.
    static func baseURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed),
              parsed.scheme?.lowercased() == "https",
              let host = parsed.host, !host.isEmpty
        else { return nil }

        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.port = parsed.port
        return components.url
    }

    static var commandsURL: URL? {
        baseURL(from: baseURLText)?.appendingPathComponent("api/dosicrew/commands")
    }

    static var acknowledgeURL: URL? {
        commandsURL?.appendingPathComponent("ack")
    }

    /// Set once Home Assistant has rejected the token, cleared the moment
    /// somebody edits either half. Not a secret, so it stays in UserDefaults.
    private static let refusedKey = "homeAssistantCollectionRefused"

    static var collectionWasRefused: Bool {
        get { UserDefaults.standard.bool(forKey: refusedKey) }
        set { UserDefaults.standard.set(newValue, forKey: refusedKey) }
    }

    /// Collecting needs both halves, and it stops asking once it has been
    /// turned away. Sending needs neither and is unaffected: the webhook has no
    /// login to fail.
    static var canCollect: Bool {
        isOn && commandsURL != nil && hasToken && !collectionWasRefused
    }
}

/// Sends the day's state to Home Assistant.
///
/// An actor because the triggers overlap by nature: saving, coming back to the
/// foreground and a change arriving from iCloud can all land within the same
/// second, and three identical messages help nobody. One send at a time, and a
/// change that arrives mid-flight causes exactly one more afterwards.
actor HomeAssistantBridge {

    static let shared = HomeAssistantBridge()

    private static let logger = Logger(subsystem: "es.reichenbach.DosiCrew", category: "homeassistant")

    /// Long enough to swallow a burst of saves, short enough that the dose is
    /// on the kitchen display before anyone has put the phone down.
    private static let settleTime: Duration = .milliseconds(700)
    private static let timeout: TimeInterval = 12

    private var sending = false
    private var changedWhileSending = false

    enum Outcome {
        case sent
        case notConfigured
        case failed(String)
    }

    /// What a dry run of the way back found, without writing anything down.
    ///
    /// Deliberately separate from `collectCommands`: a connection test that
    /// recorded doses as a side effect would be a surprise of the worst kind.
    enum Probe {
        case notConfigured
        /// Home Assistant answered, and this many doses are waiting there.
        case answered(Int)
        case refused(Int)
        case unreachable
    }

    // MARK: - Triggers

    /// Something changed. Safe to call from anywhere, including from a save on
    /// a background context; returns at once and never throws.
    nonisolated func nudge() {
        guard HomeAssistantSettings.isActive else { return }
        Task { await self.sendIfIdle() }
    }

    private func sendIfIdle() async {
        guard !sending else {
            changedWhileSending = true
            return
        }
        sending = true
        defer { sending = false }

        repeat {
            changedWhileSending = false
            try? await Task.sleep(for: Self.settleTime)
            _ = await sendNow()
            // Collected after sending, not before: Home Assistant builds its
            // list of open doses from the state it was just handed, so asking
            // first would ask about yesterday.
            await collectCommands()
        } while changedWhileSending
    }

    // MARK: - Sending

    @discardableResult
    func sendNow(to override: URL? = nil) async -> Outcome {
        guard let url = override ?? HomeAssistantSettings.webhookURL else { return .notConfigured }

        guard let body = await gather() else {
            return .failed(String(localized: "The plan could not be read."))
        }

        do {
            let data = try HomeAssistantPayload.encoded(body)
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = data
            request.timeoutInterval = Self.timeout
            // Nothing to cache and nothing to resume: the next message carries
            // the whole state again.
            request.cachePolicy = .reloadIgnoringLocalCacheData

            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed(String(localized: "No answer from Home Assistant."))
            }
            guard (200...299).contains(http.statusCode) else {
                // 403 here is almost always the firewall in front of Home
                // Assistant rather than Home Assistant itself, so the number is
                // worth showing rather than swallowing.
                Self.logger.error("Home Assistant refused the update: \(http.statusCode)")
                return .failed(String(localized: "Home Assistant answered with \(http.statusCode)."))
            }
            return .sent
        } catch {
            // The address is never logged: it is the secret.
            Self.logger.error("Sending to Home Assistant failed: \(error.localizedDescription)")
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Collecting what was ticked off elsewhere

    /// Fetches the doses somebody ticked off in Home Assistant, writes them
    /// down and says which ones are dealt with.
    ///
    /// Quiet by design. This runs on every send, almost always finds an empty
    /// queue, and must not cost anything or complain when Home Assistant is
    /// unreachable — the next send asks again.
    @discardableResult
    func collectCommands() async -> Int {
        guard HomeAssistantSettings.canCollect,
              let url = HomeAssistantSettings.commandsURL,
              let ackURL = HomeAssistantSettings.acknowledgeURL,
              let token = HomeAssistantSettings.token
        else { return 0 }

        let data: Data
        switch await get(url, token: token) {
        case .body(let received):
            data = received
        case .refused(let code):
            // Stop here rather than ask again in a minute. Home Assistant bans
            // the source address after a few rejected logins, and behind a
            // reverse proxy that address is shared by everyone at home.
            Self.logger.error("Home Assistant refused the token (\(code)); collecting is off until the settings change")
            HomeAssistantSettings.collectionWasRefused = true
            return 0
        case .later:
            return 0
        }

        let commands: [HomeAssistantCommands.Command]
        do {
            commands = try HomeAssistantCommands.decode(data)
        } catch {
            Self.logger.error("Could not read the queue: \(error.localizedDescription)")
            return 0
        }
        guard !commands.isEmpty else { return 0 }

        var handled: [String] = []
        var written = 0
        for command in commands {
            let result = await DoseBook.recordGiven(
                medicationID: command.medicationId,
                scheduledAt: command.scheduledAt,
                personName: command.by ?? String(localized: "Home Assistant"),
                takenAt: command.givenAt ?? command.scheduledAt,
                author: "homeassistant"
            )
            if result == .recorded { written += 1 }
            if HomeAssistantCommands.shouldAcknowledge(result) { handled.append(command.id) }
        }

        if !handled.isEmpty {
            await acknowledge(handled, at: ackURL, token: token)
        }
        return written
    }

    private enum Fetched {
        case body(Data)
        /// The token was turned away. Not worth repeating.
        case refused(Int)
        /// Unreachable, timed out, answered with something else. Try again.
        case later
    }

    private func get(_ url: URL, token: String) async -> Fetched {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = Self.timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .later }
            if HomeAssistantCommands.isRefusal(statusCode: http.statusCode) {
                return .refused(http.statusCode)
            }
            guard (200...299).contains(http.statusCode) else { return .later }
            return .body(data)
        } catch {
            return .later
        }
    }

    private func acknowledge(_ ids: [String], at url: URL, token: String) async {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = Self.timeout
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["ids": ids])
        // A failed acknowledgement is harmless: the command comes back next
        // time, and recording it again answers `alreadyGiven`, which is
        // acknowledged just the same.
        _ = try? await URLSession.shared.data(for: request)
    }

    /// Asks the way back whether it works — and deliberately does not act on
    /// the answer. Nothing is recorded, nothing is acknowledged; the queue is
    /// left exactly as it was.
    func probeCommands() async -> Probe {
        guard HomeAssistantSettings.isOn,
              let url = HomeAssistantSettings.commandsURL,
              let token = HomeAssistantSettings.token
        else { return .notConfigured }

        switch await get(url, token: token) {
        case .body(let data):
            let waiting = (try? HomeAssistantCommands.decode(data))?.count ?? 0
            return .answered(waiting)
        case .refused(let code):
            // Same consequence as in the real path: stop asking. Somebody is
            // looking at the screen right now, which is the best possible
            // moment to find out.
            HomeAssistantSettings.collectionWasRefused = true
            return .refused(code)
        case .later:
            return .unreachable
        }
    }

    // MARK: - Reading the plan

    private func gather() async -> HomeAssistantPayload.Body? {
        let inputs: [HomeAssistantPayload.ChildInput]? = await PersistenceController.shared
            .withBackgroundContext { context in
                let request = NSFetchRequest<Patient>(entityName: "Patient")
                request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
                let patients = (try? context.fetch(request)) ?? []

                let calendar = Calendar.current
                let dayStart = calendar.startOfDay(for: Date())
                let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart

                return patients.map { patient in
                    // Archived medications are left out: the message describes
                    // what is to be given today, and an archived medication
                    // produces no slots anyway.
                    let medications = patient.activeMedications.map { $0.snapshot() }
                    let logs = patient.sortedMedications
                        .flatMap(\.allLogs)
                        .compactMap { $0.snapshot() }
                        .filter { log in
                            guard let stamp = log.scheduledAt ?? log.takenAt else { return false }
                            return stamp >= dayStart && stamp < dayEnd
                        }
                    return HomeAssistantPayload.ChildInput(
                        name: patient.displayName,
                        medications: medications,
                        logs: logs
                    )
                }
            }

        guard let inputs else { return nil }
        return HomeAssistantPayload.build(children: inputs, sentBy: AppSettings.personName)
    }
}
