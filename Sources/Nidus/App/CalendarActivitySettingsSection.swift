//
//  CalendarActivitySettingsSection.swift
//  Nidus
//
//  Settings → Activity → Tracking: the calendar band over the day's ribbon.
//  Two switches, and a line with a way to System Settings when macOS access
//  was refused (macOS asks only once). The button that asks for access sits
//  on the band itself, where it is wanted.
//

import SwiftUI

struct CalendarActivitySettingsSection: View {
    @ObservedObject var model: NidusModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Toggle("Show calendar in Activity", isOn: model.binding(\.calendarInActivity))
            if model.calendarInActivity {
                Toggle("Show event titles", isOn: model.binding(\.calendarTitlesInActivity))
            }
            Text("Your day's events appear above the timeline. They are read from Calendar when Activity is open, and never saved.")
                .font(.caption).foregroundStyle(.secondary)
            if model.calendarInActivity, model.calendarAccess == .unavailable {
                HStack(alignment: .firstTextBaseline) {
                    Text("Calendar access is off. Turn it on in System Settings to see your calendar in Activity.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Open", action: model.openCalendarSettings)
                }
            }
        }
    }
}
