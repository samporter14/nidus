//
//  EndOfDaySettingsSection.swift
//  Nidus
//
//  Settings for the end-of-day card: on or off, the time, and whether it
//  runs at weekends. Rows of Activity's settings page.
//

import SwiftUI

struct EndOfDaySettingsSection: View {
    @ObservedObject var model: NidusModel

    var body: some View {
        NidusSettingsSection {
            settingsSectionHeader("End of day", detail: "One card a day that adds up your time and asks for tomorrow's first step.")
        } content: {
            NidusToggleRow(title: "End of day", subtitle: "Needs Track all day, and 30 minutes recorded.", isOn: model.binding(\.endOfDayEnabled))
            if model.endOfDayEnabled {
                NidusControlRow(title: "Show at") {
                    DatePicker("Show at", selection: timeBinding, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .fixedSize()
                }
                NidusToggleRow(title: "Weekdays only", isOn: model.binding(\.endOfDayWeekdaysOnly))
            }
        }
    }

    /// The picker holds a date, so the time is read and set on a day with no
    /// clock change in it.
    private var timeBinding: Binding<Date> {
        let calendar = Calendar.current
        let day = ScheduleTime.referenceDay(calendar: calendar)
        return Binding(
            get: { ScheduleTime(minutesIntoDay: model.endOfDayMinute).date(on: day, calendar: calendar) },
            set: { model.endOfDayMinute = ScheduleTime($0, calendar: calendar).minutesIntoDay })
    }
}
