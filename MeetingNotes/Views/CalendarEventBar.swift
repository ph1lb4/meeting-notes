import SwiftUI

/// Under the meeting title: the linked calendar event with its attendees, or a calendar button to link one.
struct CalendarEventBar: View {
    @Environment(AppState.self) private var state
    let meeting: Meeting
    @State private var picking = false

    var body: some View {
        Group {
            if let event = meeting.calendarEvent {
                HStack(spacing: 8) {
                    Menu {
                        if let url = event.calendarURL {
                            Button("Open in Calendar") { NSWorkspace.shared.open(url) }
                        }
                        if let url = event.joinURL {
                            Button("Open Call Link") { NSWorkspace.shared.open(url) }
                        }
                        if !event.attendees.isEmpty {
                            Button("Copy Attendees") {
                                state.copyToClipboard(event.attendees.map { a in
                                    a.email.map { "\(a.name) <\($0)>" } ?? a.name
                                }.joined(separator: "\n"))
                            }
                        }
                        Divider()
                        Button("Link Another Appointment…") { picking = true }
                        Button("Unlink Appointment") { state.linkEvent(nil, to: meeting.id) }
                    } label: {
                        Label(event.title, systemImage: "calendar")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("\(event.start.formatted(date: .abbreviated, time: .shortened)) to \(event.end.formatted(date: .omitted, time: .shortened))\(event.calendarName.map { " · \($0)" } ?? "")")

                    if !event.attendees.isEmpty {
                        AttendeeList(attendees: event.attendees)
                    }
                }
            } else {
                Button { picking = true } label: {
                    Label("Link Appointment", systemImage: "calendar.badge.plus")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Attach this meeting to a calendar appointment")
            }
        }
        .font(.callout)
        .popover(isPresented: $picking, arrowEdge: .bottom) {
            EventPicker(meeting: meeting) { picking = false }
                .environment(state)
        }
    }
}

/// Picks a calendar event for a meeting: any day, with search. Events during the recording come first.
private struct EventPicker: View {
    @Environment(AppState.self) private var state
    let meeting: Meeting
    let done: () -> Void

    @State private var day = Date()
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.calendar.isActive {
                picker
            } else {
                setup
            }
        }
        .padding(14)
        .frame(width: 360)
        .onAppear { day = meeting.createdAt }
    }

    // MARK: - Calendar off

    private var setup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Calendar is off").font(.headline)
            Text("Turn it on to attach meetings to your appointments.")
                .foregroundStyle(.secondary)
            if state.calendar.access == .denied {
                Button("Open Privacy Settings") { state.calendar.openPrivacySettings() }
            } else {
                Button("Turn On Calendar") { Task { await state.enableCalendar() } }
            }
        }
        .font(.callout)
    }

    // MARK: - Picker

    private var picker: some View {
        let _ = state.calendar.revision
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let events = searching
            ? state.calendar.search(query, around: meeting.createdAt)
            : state.calendar.events(onDayOf: day)
        let end = meeting.createdAt.addingTimeInterval(max(meeting.duration, 60))
        let suggested = searching ? [] : CalendarEvent.overlapping(events, start: meeting.createdAt, end: end)
        let rest = events.filter { e in !suggested.contains { $0.id == e.id } }

        return VStack(alignment: .leading, spacing: 10) {
            TextField("Search appointments", text: $query)
                .textFieldStyle(.roundedBorder)

            if !searching {
                HStack(spacing: 6) {
                    Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    DatePicker("", selection: $day, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.field)
                    Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    Spacer()
                    if !Calendar.current.isDate(day, inSameDayAs: meeting.createdAt) {
                        Button("Meeting Day") { day = meeting.createdAt }
                    }
                }
                .buttonStyle(.borderless)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if events.isEmpty {
                        Text(searching ? "No matching appointments" : "No appointments on this day")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }
                    if !suggested.isEmpty {
                        section("During this recording")
                        ForEach(suggested) { row($0, showDate: false) }
                        if !rest.isEmpty { section("Other appointments") }
                    }
                    ForEach(rest) { row($0, showDate: searching) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shift(_ days: Int) {
        day = Calendar.current.date(byAdding: .day, value: days, to: day) ?? day
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 6)
    }

    private func row(_ event: CalendarEvent, showDate: Bool) -> some View {
        let linked = event.id == meeting.calendarEvent?.id
        return Button {
            state.linkEvent(event, to: meeting.id)
            done()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(showDate
                     ? event.start.formatted(.dateTime.day().month(.abbreviated).hour().minute())
                     : event.start.formatted(date: .omitted, time: .shortened))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: showDate ? 96 : 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title).lineLimit(1)
                    if !event.others.isEmpty {
                        Text(event.others.map(\.name).joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if linked { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(linked)
    }
}

private struct AttendeeList: View {
    let attendees: [CalendarAttendee]

    var body: some View {
        let shown = attendees.prefix(5)
        HStack(spacing: 4) {
            Image(systemName: "person.2").foregroundStyle(.secondary)
            Text(shown.map { $0.isMe ? "\($0.name) (you)" : $0.name }.joined(separator: ", ")
                 + (attendees.count > shown.count ? " +\(attendees.count - shown.count)" : ""))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .help(attendees.map { a in
            var line = a.name
            if let email = a.email, email != a.name { line += " <\(email)>" }
            if a.isOrganizer { line += " · organizer" }
            return line
        }.joined(separator: "\n"))
    }
}
