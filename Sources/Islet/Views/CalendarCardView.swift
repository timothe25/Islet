import AppKit
import SwiftUI

struct CalendarCardView: View {
    @ObservedObject var calendar: CalendarService
    @Namespace private var selection
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(calendar.selectedDay.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .contentTransition(.numericText())
                Spacer(minLength: 4)
                if !Calendar.current.isDateInToday(calendar.selectedDay) {
                    Button("Aujourd'hui") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { calendar.select(Date()) }
                    }
                    .buttonStyle(PillButtonStyle())
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(height: 22)

            weekStrip
            content
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var weekStrip: some View {
        HStack(spacing: 0) {
            ForEach(calendar.weekDays, id: \.self) { day in
                let isSelected = Calendar.current.isDate(day, inSameDayAs: calendar.selectedDay)
                let isToday = Calendar.current.isDateInToday(day)
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { calendar.select(day) }
                } label: {
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.4))
                        let weight: NSFont.Weight = isSelected || isToday ? .bold : .medium
                        ZStack {
                            if isSelected {
                                Circle()
                                    .fill(isToday ? Color.red : .primary)
                                    .frame(width: 24, height: 24)
                                    .matchedGeometryEffect(id: "day", in: selection)
                            }
                            // Proportional digits, centered on their cap height rather than on the
                            // line box (which has more room below the baseline than above the digits).
                            Text(day.formatted(.dateTime.day()))
                                .font(.system(size: 12, weight: Font.Weight(weight)))
                                .foregroundStyle(dayColor(selected: isSelected, today: isToday))
                                .alignmentGuide(VerticalAlignment.center) { d in
                                    d[.firstTextBaseline] - NSFont.systemFont(ofSize: 12, weight: weight).capHeight / 2
                                }
                        }
                        .frame(width: 24, height: 24)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.88))
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
            }
        }
    }

    private func dayColor(selected: Bool, today: Bool) -> Color {
        switch (selected, today) {
        case (true, true): .white
        case (true, false): scheme == .dark ? .black : .white
        case (false, true): .red
        case (false, false): .primary.opacity(0.85)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch calendar.access {
        case .notDetermined:
            permissionPrompt(text: "Affichez vos événements ici.", button: "Autoriser l'accès") {
                calendar.requestAccess()
            }
        case .denied:
            permissionPrompt(text: "L'accès au calendrier est désactivé.", button: "Ouvrir les Réglages") {
                calendar.openPrivacySettings()
            }
        case .granted:
            if calendar.events.isEmpty {
                Text("Rien de prévu")
                    .foregroundStyle(.primary.opacity(0.55))
                    .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            } else {
                VerticalScroll {
                    LazyVStack(spacing: 5) {
                        ForEach(calendar.events) { event in
                            EventRow(event: event)
                                .onTapGesture { calendar.openCalendarApp() }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func permissionPrompt(text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.55))
            Button(button, action: action)
                .buttonStyle(PillButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct EventRow: View {
    var event: CalendarService.Event
    @State private var hovering = false

    private var color: Color { Color(nsColor: event.color) }

    var body: some View {
        let ongoing = event.isOngoing()
        let past = !event.isAllDay && event.end < Date()

        HStack(spacing: 8) {
            Capsule()
                .fill(color)
                .frame(width: 3)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(timeText)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if ongoing {
                Text("En cours")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(color.opacity(0.2)))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(.primary.opacity(hovering ? 0.1 : 0.05))
        )
        .opacity(past ? 0.45 : 1)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private var timeText: String {
        if event.isAllDay { return "Toute la journée" }
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        if let location = event.location, !location.isEmpty {
            return "\(start) – \(end) · \(location)"
        }
        return "\(start) – \(end)"
    }
}

private extension Font.Weight {
    init(_ weight: NSFont.Weight) {
        self = weight == .bold ? .bold : .medium
    }
}
