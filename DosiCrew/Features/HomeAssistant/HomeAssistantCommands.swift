import Foundation

/// The way back: doses that somebody ticked off in Home Assistant.
///
/// The app cannot be written into from outside — iOS does not let an app
/// listen while it is closed, and iCloud's private database refuses a server
/// entirely. So Home Assistant does not write; it *parks* what happened, and
/// the app collects it the next time it is awake anyway: when somebody records
/// a dose, opens the app, or a change arrives from the other iPhone.
///
/// The delay that follows is honest and unavoidable. It is also the same delay
/// a server-owned database would have, which is why the database stayed where
/// it is.
enum HomeAssistantCommands {

    /// One dose, already given, waiting to be written down.
    ///
    /// `id` is Home Assistant's; the app only hands it back to say "done with
    /// this one". It is never interpreted.
    struct Command: Decodable, Equatable, Identifiable {
        let id: String
        let medicationId: UUID
        /// Which planned slot this answers.
        let scheduledAt: Date
        /// When it was actually given, if Home Assistant knows. Falling back to
        /// the slot's own time is better than to "now": somebody ticking off at
        /// the kitchen display at 17:40 is recording the 17:00 dose, and "now"
        /// would turn an on-time dose into a late one.
        let givenAt: Date?
        /// Who, as far as Home Assistant can tell. Usually nobody in
        /// particular, which is why the app names the display rather than
        /// inventing a person.
        let by: String?
    }

    struct Envelope: Decodable {
        let commands: [Command]
    }

    /// Whether a command may be dropped from the queue after this outcome.
    ///
    /// The distinction that matters: `unavailable` means nothing was written
    /// *and nothing was lost* — no store was open, so the command has to
    /// survive for the next attempt. Everything else is final, including the
    /// two failures: a slot that already has a dose is done, and a medication
    /// this phone does not know will not appear by waiting. Keeping either
    /// would mean retrying forever.
    static func shouldAcknowledge(_ result: DoseBook.RecordResult) -> Bool {
        switch result {
        case .recorded, .alreadyGiven, .unknownMedication:
            return true
        case .unavailable:
            return false
        }
    }

    /// Whether an answer means "stop asking" rather than "try again later".
    ///
    /// This matters more than it looks. Home Assistant counts every rejected
    /// request as a failed login and bans the source address after a handful —
    /// and behind a reverse proxy that address is the firewall, so the ban
    /// locks out everyone, the other parent included. The app asks after every
    /// save, so a wrong token would burn through that budget in seconds.
    /// A refusal therefore switches collecting off until somebody changes the
    /// settings; anything else is a passing failure and may be retried.
    static func isRefusal(statusCode: Int) -> Bool {
        statusCode == 401 || statusCode == 403
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func decode(_ data: Data) throws -> [Command] {
        try decoder().decode(Envelope.self, from: data).commands
    }
}
