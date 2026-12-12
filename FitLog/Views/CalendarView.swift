import SwiftUI

/// カレンダー（SPEC.md §3 S14）。
/// 月表示＋部位フィルタ＋月サマリー＋日付別の記録リスト。実データ接続は Phase 3 で行う。
struct CalendarView: View {
    @State private var currentMonth = Calendar.current.date(
        from: Calendar.current.dateComponents([.year, .month], from: Date())
    ) ?? Date()
    @State private var selectedCategory: BodyPart?

    private let weekdays = ["日", "月", "火", "水", "木", "金", "土"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    monthHeader
                    categoryFilter
                    monthSummary
                    calendarGrid
                    Text("記録リストは Phase 3 で実装します。")
                        .font(.subheadline)
                        .foregroundStyle(Theme.subtext)
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("カレンダー")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var monthHeader: some View {
        HStack {
            Button(action: { shiftMonth(by: -1) }) {
                Image(systemName: "chevron.left").foregroundStyle(Theme.primary)
            }
            Spacer()
            Text(monthTitle)
                .font(.headline)
                .foregroundStyle(Theme.text)
            Spacer()
            Button(action: { shiftMonth(by: 1) }) {
                Image(systemName: "chevron.right").foregroundStyle(Theme.primary)
            }
        }
    }

    private var categoryFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "全て", isSelected: selectedCategory == nil) {
                    selectedCategory = nil
                }
                ForEach(BodyPart.allCases, id: \.self) { part in
                    filterChip(title: part.displayName, color: part.color, isSelected: selectedCategory == part) {
                        selectedCategory = part
                    }
                }
            }
        }
    }

    private func filterChip(title: String, color: Color? = nil, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let color {
                    Circle().fill(color).frame(width: 8, height: 8)
                }
                Text(title)
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? Theme.primary : Theme.card, in: Capsule())
            .foregroundStyle(isSelected ? .white : Theme.text)
        }
    }

    private var monthSummary: some View {
        HStack(spacing: 0) {
            summaryItem(value: "3", unit: "days", label: "実施日")
            Divider().padding(.vertical, 4)
            summaryItem(value: "11", unit: "個", label: "種目数")
            Divider().padding(.vertical, 4)
            summaryItem(value: "2 h 40 m", unit: "", label: "実施時間")
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func summaryItem(value: String, unit: String, label: String) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.title3.bold()).foregroundStyle(Theme.text)
                if !unit.isEmpty {
                    Text(unit).font(.caption).foregroundStyle(Theme.subtext)
                }
            }
            Text(label).font(.caption).foregroundStyle(Theme.subtext)
        }
        .frame(maxWidth: .infinity)
    }

    private var calendarGrid: some View {
        let days = daysInMonth()
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
            ForEach(weekdays.indices, id: \.self) { index in
                Text(weekdays[index])
                    .font(.caption.bold())
                    .foregroundStyle(index == 0 ? .red : index == 6 ? .blue : Theme.subtext)
            }
            ForEach(days, id: \.self) { day in
                if let day {
                    VStack(spacing: 2) {
                        Text("\(Calendar.current.component(.day, from: day))")
                            .font(.subheadline)
                            .foregroundStyle(
                                Calendar.current.isDateInToday(day) ? Theme.primary : Theme.text
                            )
                            .fontWeight(Calendar.current.isDateInToday(day) ? .bold : .regular)
                        // 実施日の部位ドット（プレースホルダー）
                        HStack(spacing: 2) {
                            if Calendar.current.component(.day, from: day) == 3 {
                                Circle().fill(BodyPart.triceps.color).frame(width: 5, height: 5)
                                Circle().fill(BodyPart.biceps.color).frame(width: 5, height: 5)
                                Circle().fill(BodyPart.shoulder.color).frame(width: 5, height: 5)
                            }
                        }
                        .frame(height: 6)
                    }
                    .frame(height: 44)
                } else {
                    Color.clear.frame(height: 44)
                }
            }
        }
        .padding()
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Helpers

    private var monthTitle: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy年M月"
        return formatter.string(from: currentMonth)
    }

    private func shiftMonth(by value: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: value, to: currentMonth) {
            currentMonth = next
        }
    }

    /// 月のカレンダーグリッド（先頭の空白を含む日付配列）。日曜始まり。
    private func daysInMonth() -> [Date?] {
        let calendar = Calendar.current
        guard let range = calendar.range(of: .day, in: .month, for: currentMonth),
              let first = calendar.date(from: calendar.dateComponents([.year, .month], from: currentMonth)) else {
            return []
        }
        let weekday = calendar.component(.weekday, from: first) // 1 = 日曜
        var days: [Date?] = Array(repeating: nil, count: weekday - 1)
        for day in range {
            days.append(calendar.date(byAdding: .day, value: day - 1, to: first))
        }
        return days
    }
}

#Preview {
    CalendarView()
}
