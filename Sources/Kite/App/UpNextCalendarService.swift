import Foundation
import EventKit

public struct UpcomingEventSnapshot: Equatable, Sendable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let calendarName: String
    public let joinURL: URL?

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        calendarName: String,
        joinURL: URL?
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.calendarName = calendarName
        self.joinURL = joinURL
    }

    public func relativeStartText(now: Date = Date()) -> String {
        if startDate <= now && endDate > now {
            return "Now"
        }
        let delta = startDate.timeIntervalSince(now)
        let minutes = Int((delta / 60.0).rounded())
        if minutes < 1 {
            return "Starting now"
        }
        if minutes < 60 {
            return "In \(minutes)m"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter.string(from: startDate)
    }
}

/// Lightweight, permission-gated EventKit service showing the next upcoming meeting
/// inside Kite's Notch Media/Today tab with 1-click Google Meet / Zoom / Teams joining.
@MainActor
public final class UpNextCalendarService: ObservableObject {
    @Published public private(set) var nextEvent: UpcomingEventSnapshot?
    @Published public private(set) var authorizationGranted: Bool = false

    private let eventStore = EKEventStore()

    public init() {}

    public func checkAuthorizationStatus() {
        if #available(macOS 14.0, *) {
            authorizationGranted = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        } else {
            authorizationGranted = EKEventStore.authorizationStatus(for: .event) == .authorized
        }
    }

    public func requestAccessAndRefresh() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                if #available(macOS 14.0, *) {
                    self.authorizationGranted = try await self.eventStore.requestFullAccessToEvents()
                } else {
                    self.authorizationGranted = try await self.eventStore.requestAccess(to: .event)
                }
            } catch {
                self.authorizationGranted = false
            }
            if self.authorizationGranted {
                self.refresh()
            }
        }
    }

    public func refresh() {
        checkAuthorizationStatus()
        guard authorizationGranted else {
            nextEvent = nil
            return
        }

        let now = Date()
        let windowStart = now.addingTimeInterval(-300)
        let windowEnd = now.addingTimeInterval(14_400) // Next 4 hours
        let predicate = eventStore.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: nil)
        let events = eventStore.events(matching: predicate)
            .filter { !$0.isAllDay && $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }

        guard let first = events.first else {
            nextEvent = nil
            return
        }

        let meetingURL = Self.extractMeetingURL(from: first.url?.absoluteString)
            ?? Self.extractMeetingURL(from: first.location)
            ?? Self.extractMeetingURL(from: first.notes)

        nextEvent = UpcomingEventSnapshot(
            id: first.eventIdentifier ?? UUID().uuidString,
            title: first.title ?? "Untitled Event",
            startDate: first.startDate,
            endDate: first.endDate,
            calendarName: first.calendar?.title ?? "Calendar",
            joinURL: meetingURL
        )
    }

    public nonisolated static func extractMeetingURL(from text: String?) -> URL? {
        guard let text, !text.isEmpty else { return nil }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let meetingHosts = [
            "meet.google.com",
            "zoom.us",
            "teams.microsoft.com",
            "webex.com",
            "whereby.com"
        ]
        for match in detector.matches(in: text, options: [], range: range) {
            guard let url = match.url,
                  let host = url.host?.lowercased(),
                  url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" else {
                continue
            }
            if meetingHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
                return url
            }
        }
        return nil
    }
}
