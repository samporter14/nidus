//
//  AwaySettings.swift
//  Nidus
//
//  The preferences behind 0.8's three additions: labelling time away from
//  the Mac, the end-of-day card, and the calendar band in Activity.
//

import Foundation

extension NidusModel.Key {
    static let awayLabels = "awayLabels"
    /// "Ask about time away": 0 is Off, otherwise a threshold in minutes.
    static let awayAskMinutes = "awayAskMinutes"
    static let awayAskingHours = "awayAskingHours"
    static let endOfDayEnabled = "endOfDayEnabled"
    /// Minutes after midnight.
    static let endOfDayMinute = "endOfDayMinute"
    static let endOfDayWeekdaysOnly = "endOfDayWeekdaysOnly"
    /// The day key the end-of-day card was last shown on (EndOfDayLedger).
    static let endOfDayShown = "endOfDayShown"
    static let calendarInActivity = "calendarInActivity"
    static let calendarTitlesInActivity = "calendarTitlesInActivity"
}

extension NidusModel {
    // MARK: Time away

    /// The labels, in their order. A damaged or missing list is the defaults.
    var awayLabels: [AwayLabel] {
        get {
            let labels = preference(Key.awayLabels, default: AwayLabel.defaults)
            return Array(labels.prefix(AwayLabel.maxCount))
        }
        set { setPreference(Array(newValue.prefix(AwayLabel.maxCount)), Key.awayLabels) }
    }

    /// Off (0) unless a threshold was chosen: an absent or damaged value is
    /// the default, which is Off.
    var awayAskMinutes: Int {
        get {
            let minutes = preference(Key.awayAskMinutes, default: ActivityAway.defaultThresholdMinutes)
            return ActivityAway.thresholdChoices.contains(minutes) ? minutes : ActivityAway.defaultThresholdMinutes
        }
        set { setPreference(newValue, Key.awayAskMinutes) }
    }

    var awayAskingHours: AwayAskingHours {
        get { preference(Key.awayAskingHours, default: AwayAskingHours()) }
        set { setPreference(newValue, Key.awayAskingHours) }
    }

    // MARK: End of day

    var endOfDayEnabled: Bool {
        get { preference(Key.endOfDayEnabled, default: true) }
        set { setPreference(newValue, Key.endOfDayEnabled) }
    }

    /// Minutes after midnight; 5:30 PM by default.
    var endOfDayMinute: Int {
        get { min(max(0, preference(Key.endOfDayMinute, default: 17 * 60 + 30)), 24 * 60 - 1) }
        set { setPreference(newValue, Key.endOfDayMinute) }
    }

    var endOfDayWeekdaysOnly: Bool {
        get { preference(Key.endOfDayWeekdaysOnly, default: true) }
        set { setPreference(newValue, Key.endOfDayWeekdaysOnly) }
    }

    // MARK: Calendar in Activity

    var calendarInActivity: Bool {
        get { preference(Key.calendarInActivity, default: true) }
        set { setPreference(newValue, Key.calendarInActivity) }
    }

    var calendarTitlesInActivity: Bool {
        get { preference(Key.calendarTitlesInActivity, default: true) }
        set { setPreference(newValue, Key.calendarTitlesInActivity) }
    }
}
