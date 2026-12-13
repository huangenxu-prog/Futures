import SwiftUI
import UIKit

struct FinancialCalendarView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.qihuiThemeRevision) private var themeRevision
    @Environment(\.scenePhase) private var scenePhase
    private enum Category: String, CaseIterable {
        case economic = "经济数据"
        case industry = "产业报告"
        case holiday = "交易假期"
        var wire: String { self == .economic ? "economic" : "industry" }
    }
    private enum Range: String, CaseIterable {
        case yesterday = "昨天", today = "今天", tomorrow = "明天", week = "本周", next = "下周"
        func bounds(_ now: Date) -> (Date, Date) {
            switch self {
            case .week: return FinancialCalendarDates.week(0, now: now)
            case .next: return FinancialCalendarDates.week(1, now: now)
            case .yesterday:
                let d = FinancialCalendarDates.adding(-1, to: now); return (d,d)
            case .tomorrow:
                let d = FinancialCalendarDates.adding(1, to: now); return (d,d)
            case .today: return (now,now)
            }
        }
    }
    @State private var category = Category.economic
    @State private var range = Range.today
    @State private var monthOffset = 0
    @State private var clock = Date()
    @State private var minimum = 3
    @State private var country = ""
    @State private var selectedDay: String?
    @State private var selectedEvent: FinancialCalendarEvent?
    @State private var eventCache: [String: FinancialCalendarResponse] = [:]
    @State private var holidayCache: [String: FinancialHolidayResponse] = [:]
    @State private var failureKey: String?
    @State private var loadingKey: String?
    @State private var requestID = UUID()
    @State private var refreshID = 0
    private let accent = Color.orange
    private var bounds: (Date,Date) {
        category == .holiday ? FinancialCalendarDates.month(monthOffset, now: clock) : range.bounds(clock)
    }
    private var start: String { FinancialCalendarDates.key(bounds.0) }
    private var end: String { FinancialCalendarDates.key(bounds.1) }
    private var key: String { category.rawValue + "/" + start + "/" + end }
    private var events: FinancialCalendarResponse? { eventCache[key] }
    private var holidays: FinancialHolidayResponse? { holidayCache[key] }
    private var visibleEvents: [FinancialCalendarEvent] {
        (events?.events ?? []).filter {
            (category != .economic || minimum == 0 || ($0.importance ?? 0) >= minimum) &&
            (country.isEmpty || $0.country == country)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            categories
            if category == .holiday { monthBar } else { dateBar }
            statusLine
            if category == .holiday { holidayContent } else { eventContent }
        }
        .foregroundStyle(MarketPalette.ink)
        .background(MarketPalette.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .background(CalendarEdgeReturn { dismiss() })
        .task(id: key + "/" + String(refreshID) + "/" + String(describing: scenePhase)) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await load()
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
                clock = Date()
            }
        }
        .onChange(of: category) { _, _ in country = ""; selectedDay = nil }
        .onChange(of: monthOffset) { _, _ in selectedDay = nil }
        .sheet(item: $selectedEvent) { event in
            detail(event)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 20, weight: .semibold))
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("返回")
            Spacer()
            Text("财经日历").font(.system(size: 20, weight: .semibold))
            Spacer()
            Menu {
                if category != .holiday {
                    if category == .economic {
                        Picker("重要程度", selection: $minimum) {
                            Text("全部").tag(0)
                            Text("三级及以上").tag(3)
                            Text("四级").tag(4)
                        }
                    }
                    Picker("国家 / 地区", selection: $country) {
                        Text("全部").tag("")
                        ForEach(Array(Set((events?.events ?? []).map(\.country).filter { !$0.isEmpty })).sorted(), id: \.self) {
                            Text($0).tag($0)
                        }
                    }
                }
                Button("刷新", systemImage: "arrow.clockwise") {
                    clock = Date(); refreshID += 1
                }
            } label: {
                Image(systemName: "calendar").font(.system(size: 21)).frame(width: 44, height: 44)
            }.accessibilityLabel("财经日历筛选与刷新")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
    }

    private var categories: some View {
        HStack(spacing: 1) {
            ForEach(Category.allCases, id: \.self) { item in
                Button { category = item } label: {
                    Text(item.rawValue).font(.system(size: 15, weight: category == item ? .semibold : .regular))
                        .foregroundStyle(category == item ? Color.white : MarketPalette.ink)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background(category == item ? accent : MarketPalette.raised)
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(category == item ? .isSelected : [])
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MarketPalette.divider, lineWidth: 0.5))
        .padding(.horizontal, 14).padding(.vertical, 7)
    }

    private var dateBar: some View {
        HStack(spacing: 0) {
            ForEach(Range.allCases, id: \.self) { item in
                Button { range = item; clock = Date() } label: {
                    VStack(spacing: 0) {
                        Text(item.rawValue).font(.system(size: 14))
                            .frame(maxWidth: .infinity).frame(height: 40)
                        Rectangle().fill(range == item ? accent : Color.clear).frame(height: 2)
                    }
                    .background(range == item ? accent.opacity(0.15) : Color.clear)
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(range == item ? .isSelected : [])
            }
        }.background(MarketPalette.raised)
    }

    private var monthBar: some View {
        HStack {
            Button { monthOffset = max(-12, monthOffset - 1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }.disabled(monthOffset <= -12)
            Spacer()
            Text(String(start.prefix(7)).replacingOccurrences(of: "-", with: "年") + "月")
                .font(.system(size: 16, weight: .semibold))
            Spacer()
            Button { monthOffset = min(12, monthOffset + 1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }.disabled(monthOffset >= 12)
        }.buttonStyle(.plain).background(MarketPalette.raised)
    }

    private var statusLine: some View {
        let times = category == .holiday ? [holidays?.fetchedAt].compactMap { $0 } : (events?.coverage.compactMap(\.fetchedAt) ?? [])
        let incomplete = category == .holiday
            ? holidays?.coverage != "fresh" || (holidays?.days.contains { $0.status == "unknown" } ?? false)
            : events?.coverage.contains { $0.status != "fresh" } ?? true
        return HStack(spacing: 6) {
            if loadingKey == key { ProgressView().controlSize(.mini) }
            Text("北京时间")
            Spacer()
            if failureKey == key {
                Text("刷新失败").foregroundStyle(accent)
            } else if incomplete {
                Text("数据待更新 / 部分未覆盖").foregroundStyle(accent)
            }
            if let time = times.min() {
                Text(updatedTime(time))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(MarketPalette.muted)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func updatedTime(_ timestamp: Int) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = FinancialCalendarDates.calendar.timeZone
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    private var eventContent: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                if visibleEvents.isEmpty {
                    Text(events == nil || events?.coverage.contains(where: { $0.status == "unavailable" }) == true
                         ? "日程尚未获取" : "当前筛选下暂无事件")
                        .foregroundStyle(MarketPalette.muted).padding(.vertical, 44)
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(Set(visibleEvents.map(\.date))).sorted(), id: \.self) { day in
                    Section {
                        ForEach(visibleEvents.filter { $0.date == day }) { event in
                            Button { selectedEvent = event } label: { timelineRow(event) }
                                .buttonStyle(.plain)
                        }
                    } header: {
                        Text(day).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MarketPalette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(MarketPalette.raised)
                    }
                }
            }
        }.refreshable { await load() }
    }

    private func stars(_ event: FinancialCalendarEvent) -> some View {
        HStack(spacing: 2) {
            if let importance = event.importance, (1...4).contains(importance) {
                ForEach(1...4, id: \.self) { n in
                    Image(systemName: "star.fill").font(.system(size: 10))
                        .foregroundStyle(n <= importance ? Color.yellow : MarketPalette.divider)
                }
            } else {
                Text("官方日程").font(.system(size: 10)).foregroundStyle(MarketPalette.muted)
            }
        }
    }

    private func timelineRow(_ event: FinancialCalendarEvent) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text(event.time ?? "待定").font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(MarketPalette.muted).frame(width: 46, alignment: .trailing)
                .padding(.top, 3)
            ZStack(alignment: .top) {
                Rectangle().fill(MarketPalette.divider).frame(width: 1)
                Circle().fill(MarketPalette.muted).frame(width: 7, height: 7).padding(.top, 6)
            }.frame(width: 10)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(event.flag).font(.system(size: 19))
                    stars(event)
                    Spacer(minLength: 0)
                    Text(event.sourceLabel).font(.system(size: 10)).foregroundStyle(MarketPalette.muted)
                }
                Text(event.title).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(MarketPalette.ink).fixedSize(horizontal: false, vertical: true)
                if !event.previous.isEmpty || !event.forecast.isEmpty || !event.actual.isEmpty {
                    HStack(alignment: .top, spacing: 4) {
                        metric("前值", event.display(event.revised.isEmpty ? event.previous : event.revised))
                        metric("预测值", event.display(event.forecast))
                        metric("公布值", event.actual.isEmpty ? "待公布" : event.display(event.actual), emphasized: true)
                    }
                }
                Divider().overlay(MarketPalette.divider)
            }.padding(.bottom, 10)
        }.padding(.horizontal, 12).padding(.top, 12)
            .contentShape(Rectangle())
    }

    private func metric(_ label: String, _ value: String, emphasized: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11)).foregroundStyle(MarketPalette.muted)
            Text(value).font(.system(size: 13, weight: emphasized ? .semibold : .regular))
                .foregroundStyle(emphasized ? MarketPalette.ink : MarketPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var holidayContent: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("国内期货日盘 · 海外休市及夜盘尚未覆盖")
                    .font(.system(size: 12)).foregroundStyle(MarketPalette.muted)
                holidayGrid
                Divider()
                ForEach((holidays?.days ?? []).filter {
                    selectedDay == nil ? $0.status != "trading" : $0.date == selectedDay
                }) { day in
                    HStack {
                        Text(day.date).monospacedDigit().font(.system(size: 14))
                        Spacer()
                        Text(day.label).foregroundStyle(day.status == "holiday" ? accent : MarketPalette.muted)
                    }.padding(.vertical, 8).padding(.horizontal, 14)
                }
                if holidays == nil {
                    Text("交易日历尚未获取").foregroundStyle(MarketPalette.muted).padding()
                }
                if selectedDay != nil {
                    Button("显示整月") { selectedDay = nil }.foregroundStyle(accent)
                }
            }.padding(.vertical, 12)
        }.refreshable { await load() }
    }

    private var holidayGrid: some View {
        let c = FinancialCalendarDates.calendar
        let count = c.range(of: .day, in: .month, for: bounds.0)?.count ?? 0
        let pad = c.component(.weekday, from: bounds.0) - 1
        let lookup = Dictionary((holidays?.days ?? []).map { ($0.date, $0.status) }, uniquingKeysWith: { _, b in b })
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 7) {
            ForEach(["周日","周一","周二","周三","周四","周五","周六"], id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(MarketPalette.muted) }
            ForEach(0..<(pad + count), id: \.self) { index in
                if index < pad {
                    Color.clear.frame(height: 39)
                } else {
                    let day = index - pad + 1
                    let date = FinancialCalendarDates.key(FinancialCalendarDates.adding(day-1, to: bounds.0))
                    Button { selectedDay = selectedDay == date ? nil : date } label: {
                        VStack(spacing: 3) {
                            Text(String(day)).font(.system(size: 15))
                                .frame(width: 30, height: 27)
                                .background(date == selectedDay ? accent.opacity(0.5) : date == FinancialCalendarDates.key(clock) ? MarketPalette.raised : Color.clear, in: Circle())
                            Circle().fill(lookup[date] == "holiday" ? Color.red : lookup[date] == "weekend" ? MarketPalette.muted : lookup[date] == "unknown" ? accent : Color.clear)
                                .frame(width: 4, height: 4)
                        }.frame(maxWidth: .infinity).frame(height: 39)
                    }.buttonStyle(.plain)
                }
            }
        }.padding(.horizontal, 12)
    }

    private func detail(_ event: FinancialCalendarEvent) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text(event.flag + "  " + event.title).font(.title3.weight(.semibold))
                stars(event)
                detailLine("发布时间", event.date + " " + (event.time ?? "待定") + "（北京时间）")
                detailLine("来源", event.sourceLabel)
                detailLine("前值", event.display(event.previous))
                if !event.revised.isEmpty { detailLine("修正值", event.display(event.revised)) }
                detailLine("预测值", event.display(event.forecast))
                detailLine("公布值", event.actual.isEmpty ? "未提供" : event.display(event.actual))
                if let verifiedOn = event.verifiedOn { detailLine("日程核对日期", verifiedOn) }
                if !event.description.isEmpty {
                    Text("事件说明").font(.headline)
                    Text(event.description).font(.subheadline).foregroundStyle(MarketPalette.muted)
                }
                if let raw = event.sourceUrl, let url = URL(string: raw), url.scheme == "https" {
                    Link("官方来源", destination: url).foregroundStyle(accent)
                }
            }.padding(20)
        }.background(MarketPalette.background.ignoresSafeArea())
    }
    private func detailLine(_ name: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(name).foregroundStyle(MarketPalette.muted)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }.font(.system(size: 14))
    }

    @MainActor private func load() async {
        let scope = key, tab = category, first = start, last = end
        let id = UUID()
        requestID = id
        loadingKey = scope
        defer { if requestID == id { loadingKey = nil } }
        do {
            if tab == .holiday {
                let data = try await FinancialCalendarAPI.holidays(start: first, end: last)
                guard !Task.isCancelled, requestID == id, scope == key else { return }
                holidayCache[scope] = data
            } else {
                let data = try await FinancialCalendarAPI.events(start: first, end: last, category: tab.wire)
                guard !Task.isCancelled, requestID == id, scope == key else { return }
                eventCache[scope] = data
            }
            failureKey = nil
        } catch {
            guard !Task.isCancelled, requestID == id, scope == key else { return }
            failureKey = scope
        }
    }
}


// Page-local edge fallback for pushed calendar and analysis pages.
// Native edge pop retains priority. Never change shared navigation delegates
// or enabled states; only the visible destination owns this recognizer.
struct CalendarEdgeReturn: UIViewControllerRepresentable {
    // Only the failing phone form opts in; existing calendar and iPad paths
    // retain native interactive pop priority and their original attachment.
    var prioritizesPageEdge = false
    let onReturn: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.prioritizesPageEdge = prioritizesPageEdge
        controller.onReturn = onReturn
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onReturn = onReturn
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.detach()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var onReturn: (() -> Void)?
        var prioritizesPageEdge = false
        private weak var owner: UIViewController?
        private weak var navigation: UINavigationController?
        private var edge: UIScreenEdgePanGestureRecognizer?

        override func loadView() {
            view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        private var visible = false

        private func trace(_ message: String) {
            #if DEBUG
            if prioritizesPageEdge && ProcessInfo.processInfo.arguments.contains("-edge-return-diagnostics") {
                print("PHONE_PAGE_EDGE " + message)
            }
            #endif
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            visible = true
            attach()
            // SwiftUI can finish mounting the representable after appearance.
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            if visible { attach() }
        }

        override func viewWillDisappear(_ animated: Bool) {
            visible = false
            detach()
            super.viewWillDisappear(animated)
        }

        private func attach() {
            guard visible, edge == nil, view.window != nil,
                  let nav = navigationController,
                  let top = nav.topViewController, nav.viewControllers.count > 1,
                  let host = top.viewIfLoaded, view.isDescendant(of: host) else { return }

            let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handle(_:)))
            gesture.edges = .left
            gesture.maximumNumberOfTouches = 1
            gesture.delegate = self
            if !prioritizesPageEdge, let native = nav.interactivePopGestureRecognizer {
                gesture.require(toFail: native)
            }
            // Do not wait for full-content or scroll pans: a valid edge
            // swipe must win over those, while interior pans remain untouched.
            // On the phone form, attach at the navigation container, outside
            // the collection view. Only the foreground destination can return.
            (prioritizesPageEdge ? nav.view! : host).addGestureRecognizer(gesture)
            owner = top
            navigation = nav
            edge = gesture
            trace("attached native=\(nav.interactivePopGestureRecognizer?.isEnabled == true)")
        }

        func detach() {
            if let edge {
                edge.view?.removeGestureRecognizer(edge)
            }
            edge = nil
            owner = nil
            navigation = nil
        }

        private var canReturn: Bool {
            guard let nav = navigation, let owner else { return false }
            return nav.topViewController === owner &&
                nav.viewControllers.count > 1 &&
                nav.transitionCoordinator == nil &&
                owner.presentedViewController == nil &&
                nav.presentedViewController == nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard canReturn, let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer else {
                trace("begin rejected: inactive destination or transition")
                return false
            }
            let velocity = pan.velocity(in: pan.view)
            let accepted = velocity.x > abs(velocity.y)
            trace("begin accepted=\(accepted)")
            return accepted
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === edge, let nav = navigation, let host = owner?.viewIfLoaded else { return false }
            if other === nav.interactivePopGestureRecognizer { return prioritizesPageEdge }
            guard other is UIPanGestureRecognizer, let otherView = other.view else { return false }
            if #available(iOS 26.0, *), other === nav.interactiveContentPopGestureRecognizer {
                return true
            }
            return otherView === host || otherView.isDescendant(of: host)
        }

        @objc private func handle(_ gesture: UIScreenEdgePanGestureRecognizer) {
            if gesture.state == .began { trace("began") }
            guard gesture.state == .ended else { return }
            guard canReturn else { trace("end rejected: inactive destination or transition"); return }
            let offset = gesture.translation(in: gesture.view)
            let width = gesture.view?.bounds.width ?? 0
            let minimum = UIDevice.current.userInterfaceIdiom == .pad ? min(120, max(60, width * 0.22)) : max(60, width * 0.22)
            guard offset.x >= minimum, offset.x > abs(offset.y) else { trace("end rejected: insufficient rightward travel"); return }
            trace("dismiss")
            onReturn?()
        }
    }
}
