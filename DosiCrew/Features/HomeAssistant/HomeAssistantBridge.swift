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
        return HomeAssistantPayload.build(children: inputs)
    }
}
