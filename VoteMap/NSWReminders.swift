import SwiftUI
import UserNotifications
import BackgroundTasks

private struct NSWMilestone: Identifiable {
    let id, title, body: String
    let date: DateComponents
    init(_ key: String, _ day: Int, _ hour: Int, _ title: String, _ body: String) {
        id = "nsw.2027." + key
        self.title = title
        self.body = body
        date = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "Australia/Sydney"),
                              year: 2027, month: day == 25 ? 2 : 3, day: day, hour: hour, minute: 0)
    }
    static let all = [
        NSWMilestone("ballot", 25, 10, "Ballot draw", "The NSW candidate announcement and ballot draw are scheduled for today."),
        NSWMilestone("early", 6, 8, "Early voting opens", "Check your eligibility and local early voting centre hours."),
        NSWMilestone("postal", 8, 9, "Postal application deadline", "Applications close at 6 pm today, Sydney time."),
        NSWMilestone("last", 12, 9, "Last day of early voting", "Early voting closes at 6 pm today, Sydney time."),
        NSWMilestone("poll", 13, 8, "Election day", "Voting is open until 6 pm, NSW time."),
        NSWMilestone("close", 13, 18, "Polls close", "Follow the Assembly and Council counts in AusVotes as results arrive.")
    ]
}

struct NSWReminders: View {
    @Environment(\.scenePhase) private var phase
    @State private var scheduled = Set<String>()
    @State private var error: String?
    @State private var busy = false
    @AppStorage(NSWCountAlerts.enabledKey) private var countAlerts = false
    private let center = UNUserNotificationCenter.current()
    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        f.dateFormat = "EEE d MMM · h:mm a"
        return f
    }()
    var body: some View {
        List {
            Section {
                ForEach(NSWMilestone.all) { event in
                    let date = event.date.date ?? .distantPast
                    Toggle(isOn: Binding(get: { scheduled.contains(event.id) }, set: { toggle(event, enabled: $0) })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(event.title)
                            Text(Self.format.string(from: date)).font(.subheadline).foregroundStyle(.secondary)
                            Text(event.body).font(.caption).foregroundStyle(.secondary)
                        }
                    }.disabled(busy || date <= .now)
                }
            } header: { Text("2027 reminders · Sydney time") } footer: {
                Text("Times show when your reminder is scheduled. Turn one on to allow notifications on this device.")
            }
            Section {
                Toggle("Election night count", isOn: Binding(get: { countAlerts }, set: { toggle(nil, enabled: $0) }))
                    .disabled(busy || Date.now > NSWCountAlerts.end)
            } footer: {
                Text("Get one provisional Assembly update when results are available on election night. Delivery depends on iOS background refresh and internet access. Open the app for the latest figures.")
            }
            if let error {
                Section {
                    Text(error)
                    Link("Notification settings", destination: URL(string: UIApplication.openNotificationSettingsURLString)!)
                }
            }
        }
        .navigationTitle("NSW reminders")
        .task(id: phase) {
            guard phase == .active else { return }
            scheduled = Set(await center.pendingNotificationRequests().map(\.identifier))
            if await center.notificationSettings().authorizationStatus == .denied {
                error = "Notifications are turned off for AusVotes."
            } else { error = nil }
        }
    }
    private func toggle(_ event: NSWMilestone?, enabled: Bool) {
        busy = true
        Task {
            defer { busy = false }
            do {
                if enabled {
                    guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                        error = "Allow notifications for AusVotes in Settings to receive reminders."
                        return
                    }
                }
                if let event {
                    if enabled {
                        let content = UNMutableNotificationContent()
                        content.title = "NSW election · \(event.title)"
                        content.body = event.body
                        content.sound = .default
                        try await center.add(UNNotificationRequest(identifier: event.id, content: content,
                            trigger: UNCalendarNotificationTrigger(dateMatching: event.date, repeats: false)))
                        scheduled.insert(event.id)
                    } else {
                        center.removePendingNotificationRequests(withIdentifiers: [event.id])
                        scheduled.remove(event.id)
                    }
                } else {
                    if enabled { try NSWCountAlerts.schedule() }
                    else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: NSWCountAlerts.identifier) }
                    countAlerts = enabled
                }
                error = nil
            } catch {
                self.error = "The reminder couldn’t be scheduled. Check notification and background refresh settings."
            }
        }
    }
}

enum NSWCountAlerts {
    static let identifier = "com.stephenleung.ausvotes.nsw"
    static let enabledKey = "nsw.2027.alerts"
    static let close = LiveSource.byElectionID["nsw-2027"]!.upcoming!.pollsClose
    static let end = close.addingTimeInterval(6 * 3600)

    static func schedule() throws {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = max(close.addingTimeInterval(3600), Date.now.addingTimeInterval(15 * 60))
        try BGTaskScheduler.shared.submit(request)
    }

    static func refresh() async {
        guard UserDefaults.standard.bool(forKey: enabledKey), Date.now < end else { return }
        try? schedule()
        guard Date.now >= close, let base = RemoteData.baseURL else { return }
        do {
            let request = URLRequest(url: base.appending(path: "nsw-2027.json"),
                                     cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let count = try JSONDecoder().decode(Election.self, from: data)
            let reporting = count.seats.count { $0.formal > 0 }
            guard count.id == "nsw-2027", reporting > 0, reporting <= 93, !Task.isCancelled,
                  Date.now < end, UserDefaults.standard.bool(forKey: enabledKey) else { return }
            let content = UNMutableNotificationContent()
            content.title = "NSW Assembly · election night"
            content.body = "\(reporting) of 93 districts reporting votes. Open AusVotes to follow the provisional count."
            content.sound = .default
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "nsw.2027.count", content: content, trigger: nil))
            UserDefaults.standard.set(false, forKey: enabledKey)
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        } catch { /* A later background refresh can retry until midnight. */ }
    }
}
