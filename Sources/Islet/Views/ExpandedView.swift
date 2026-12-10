import SwiftUI

struct ExpandedView: View {
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        let notch = vm.notch.size
        let width = vm.openWidth

        VStack(spacing: 0) {
            HeaderView(vm: vm, battery: vm.battery, shelf: vm.shelf, timer: vm.timer, notifications: vm.notifications)
                .frame(height: notch.height)

            ZStack {
                switch vm.tab {
                case .home:
                    HomeView(vm: vm)
                        .transition(.islandSlide(.leading))
                case .notifications:
                    NotificationsView(vm: vm, notifications: vm.notifications)
                        .transition(.islandSlide(.trailing))
                case .timer:
                    TimerView(timer: vm.timer)
                        .transition(.islandContent(anchor: .center))
                case .shelf:
                    ShelfView(shelf: vm.shelf, isTargeted: vm.isDropTargeted)
                        .transition(.islandSlide(.trailing))
                }
            }
            .padding(.top, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        // Fixed size: the island's frame animates around it and reveals it, without re-layout.
        .frame(width: width, height: notch.height + NotchViewModel.openContentHeight, alignment: .top)
    }
}

// MARK: - Header (lives on both sides of the camera)

private struct HeaderView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var battery: BatteryService
    @ObservedObject var shelf: ShelfStore
    @ObservedObject var timer: TimerService
    @ObservedObject var notifications: NotificationService

    var body: some View {
        let notch = vm.notch.size.width
        // Room left of the camera (content is inset by 20 pt on each side).
        let tabBudget = (vm.openWidth - 40 - notch) / 2 - 10
        HStack(spacing: 0) {
            // Drops the selected tab's title rather than ever sliding under the camera.
            ViewThatFits(in: .horizontal) {
                tabs(showTitle: true)
                tabs(showTitle: false)
            }
            .frame(maxWidth: tabBudget, alignment: .leading)
            Spacer(minLength: notch + 20)
            HStack(spacing: 10) {
                if battery.hasBattery {
                    HStack(spacing: 5) {
                        Text("\(battery.level) %")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.primary.opacity(0.7))
                        BatteryGlyph(level: battery.level, charging: battery.isCharging)
                    }
                    .help(battery.isCharging ? "En charge" : (battery.isPluggedIn ? "Branché" : "Sur batterie"))
                }
                IslandIconButton(symbol: "gearshape.fill", size: 12, frame: 24, help: "Réglages") {
                    vm.close()
                    vm.openSettings?()
                }
            }
        }
        .padding(.top, 2)
    }

    private func tabs(showTitle: Bool) -> some View {
        TabSwitcher(tab: $vm.tab, tabs: vm.visibleTabs, shelfCount: shelf.items.count, timerActive: timer.isActive,
                    unread: notifications.unreadCount, showTitle: showTitle)
            .fixedSize()
    }
}

private struct TabSwitcher: View {
    @Binding var tab: NotchViewModel.Tab
    var tabs: [NotchViewModel.Tab]
    var shelfCount: Int
    var timerActive: Bool
    var unread: Int
    var showTitle: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.islandTheme) private var theme
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { item in
                let selected = tab == item
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) { tab = item }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 10, weight: .bold))
                        if selected && showTitle {
                            Text(item.title)
                                .font(.system(size: 11, weight: .semibold))
                                .fixedSize()
                                .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                        }
                        if item == .notifications && unread > 0 && !selected {
                            Text("\(min(unread, 99))")
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .foregroundStyle(theme.onAccent)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 14, minHeight: 14)
                                .background(Capsule().fill(theme.uiAccent))
                                .transition(.scale.combined(with: .opacity))
                        }
                        if item == .timer && timerActive && !selected {
                            Circle()
                                .fill(.orange)
                                .frame(width: 5, height: 5)
                                .transition(.scale.combined(with: .opacity))
                        }
                        if item == .shelf && shelfCount > 0 && !selected {
                            Text("\(shelfCount)")
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                                .padding(.horizontal, 4)
                                .frame(minWidth: 14, minHeight: 14)
                                .background(Capsule().fill(.primary.opacity(0.22)))
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .foregroundStyle(selected ? AnyShapeStyle(scheme == .dark ? Color.black : .white) : AnyShapeStyle(.primary.opacity(0.7)))
                    .background {
                        if selected {
                            Capsule()
                                .fill(.primary)
                                .matchedGeometryEffect(id: "selection", in: selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.92))
                .accessibilityLabel(item.title)
            }
        }
        .padding(2)
        .islandGlass(Capsule())
    }
}

// MARK: - Home

private struct HomeView: View {
    @ObservedObject var vm: NotchViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            // The player takes ~58 % of the width, whatever the island size.
            MediaPlayerView(media: vm.media, volume: vm.volume, visible: vm.expandedVisible)
                .frame(width: ((vm.openWidth - 40 - 33) * 0.58).rounded())
            Rectangle()
                .fill(.primary.opacity(0.08))
                .frame(width: 1)
                .padding(.vertical, 6)
            CalendarCardView(calendar: vm.calendar)
        }
    }
}
