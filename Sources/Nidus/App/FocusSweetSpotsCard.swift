//
//  FocusSweetSpotsCard.swift
//  Nidus
//
//  The same look back from Stats and Activity. This uses the outcomes
//  recorded with each timer, even when Activity tracking is off.
//

import SwiftUI

struct FocusSweetSpotsCard: View {
    @ObservedObject var model: NidusModel
    var now: Date? = nil
    var calendar: Calendar = .current
    var projectID: UUID? = nil

    private struct Request: Equatable, Sendable {
        let version: Int?
        let day: Date
        let calendar: Calendar
        let projectID: UUID?
    }

    @State private var loaded: (request: Request, report: FocusSweetSpots)?
    @State private var axis = FocusSweetSpots.Axis.startHour

    var body: some View {
        let instant = now ?? Date()
        let request = Request(version: model.controller?.historyVersion, day: calendar.startOfDay(for: instant),
                              calendar: calendar, projectID: projectID)
        NidusSettingsSection {
            let scope = projectID == nil ? "All projects" : "Selected project"
            settingsSectionHeader("Focus sweet spots", detail: "Last \(FocusSweetSpots.weeks) weeks · \(scope) · All categories")
        } content: {
            VStack(alignment: .leading, spacing: NidusSpacing.md) {
                if let loaded, loaded.request == request {
                    content(loaded.report)
                } else {
                    ProgressView("Reading timer history…").controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, NidusSpacing.sm)
            .task(id: request) {
                // No scan on timer ticks. Never display an old project's
                // numbers, or a result that came back after Clear history.
                let sessions = model.controller?.history.sessions ?? []
                let report = await Task.detached(priority: .userInitiated) {
                    FocusSweetSpots(sessions: sessions, now: instant, calendar: request.calendar, projectID: request.projectID)
                }.value
                guard !Task.isCancelled else { return }
                if loaded == nil {
                    axis = FocusSweetSpots.Axis.allCases.first { report[$0].groups.count >= 2 } ?? .startHour
                }
                loaded = (request, report)
            }
        }
    }

    @ViewBuilder
    private func content(_ report: FocusSweetSpots) -> some View {
        let total = report.total
        if total.sessions == 0 {
            hint(model.recordsHistory
                 ? "Use timed sessions to see when you most often finish the timer and which lengths you finish most often."
                 : "Session history is off. Turn on Record sessions in Stats to compare timers here.")
        } else {
            Text("\(total.completed) of \(total.sessions) timed sessions completed over \(FocusFormat.days(total.days))")
                .font(.solanum(.body, weight: .medium))
                .foregroundStyle(Solanum.ink)
            Picker("Compare timer completion by", selection: $axis) {
                Text("Start time").tag(FocusSweetSpots.Axis.startHour)
                Text("Planned length").tag(FocusSweetSpots.Axis.plannedMinutes)
                Text("Weekday").tag(FocusSweetSpots.Axis.weekday)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Compare timer completion by")

            let comparison = report[axis]
            if comparison.groups.count < 2 {
                hint("To compare \(axis.groupName), record at least \(FocusSweetSpots.minimumSessions) timers across \(FocusSweetSpots.minimumDays) days in each of two groups.")
            } else if comparison.leader == nil {
                hint("The top two completion rates are less than \(FocusSweetSpots.minimumLead) percentage points apart.")
            }
            ForEach(comparison.groups.prefix(4)) { group in
                row(group, highlighted: comparison.leader?.id == group.id)
            }
            if comparison.groups.count > 4 {
                DisclosureGroup("More \(axis.groupName)") {
                    ForEach(comparison.groups.dropFirst(4)) { group in row(group, highlighted: false) }
                }
            }
            DisclosureGroup("How these rates are calculated") {
                hint("A timer counts as completed when it reaches zero. Ending early counts against the rate. Open-ended sessions and timers that expired while Nidus was closed are left out. Planned length includes extensions. Blocks count once per session and don’t affect the rate.\n\nEach group needs \(FocusSweetSpots.minimumSessions) timers on at least \(FocusSweetSpots.minimumDays) days. A highlight means the highest rate led the next by at least \(FocusSweetSpots.minimumLead) percentage points.")
                    .padding(.top, NidusSpacing.xs)
            }
            .font(.solanum(.label))
        }
    }

    private func row(_ group: FocusSweetSpots.Group, highlighted: Bool) -> some View {
        let sample = group.sample
        let percentage = sample.rate.formatted(.percent.precision(.fractionLength(0)))
        let title = axis.label(group.id, calendar: calendar)
        return VStack(alignment: .leading, spacing: NidusSpacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title)
                    .font(.solanum(.body, weight: .semibold))
                    .foregroundStyle(Solanum.ink)
                if highlighted {
                    Text("Highest rate")
                        .font(.solanum(.caption, weight: .medium))
                        .foregroundStyle(Solanum.clayText)
                }
                Spacer(minLength: 4)
                Text(verbatim: percentage)
                    .font(.solanum(.body, weight: .semibold, design: .rounded))
                    .foregroundStyle(Solanum.ink)
                    .monospacedDigit()
            }
            SolanumMagnitudeBar(fraction: sample.rate, color: sample.completed == 0 ? .clear : (highlighted ? Solanum.focus : Solanum.inkMuted))
            hint("\(sample.completed) of \(sample.sessions) completed · \(FocusFormat.days(sample.days)) · \(sample.withBlocks) with blocks")
        }
        .accessibilityElement(children: .combine)
    }

    private func hint(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.solanum(.caption))
            .foregroundStyle(Solanum.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension FocusSweetSpots.Axis {
    var groupName: String {
        switch self {
        case .startHour: "\(FocusSweetSpots.windowHours)-hour start windows"
        case .plannedMinutes: "planned lengths"
        case .weekday: "weekdays"
        }
    }

    func label(_ key: Int, calendar: Calendar) -> String {
        switch self {
        case .startHour:
            // These are already local hours. Format on a fixed clock so
            // a daylight-saving transition can't shift either endpoint.
            func hour(_ value: Int) -> String {
                Date(timeIntervalSinceReferenceDate: Double(value * 3600)).formatted(Date.FormatStyle(timeZone: .gmt).hour())
            }
            return "\(hour(key))–\(hour(key + FocusSweetSpots.windowHours))"
        case .plannedMinutes: return FocusFormat.duration(minutes: key)
        case .weekday: return calendar.weekdaySymbols[key - 1]
        }
    }
}
