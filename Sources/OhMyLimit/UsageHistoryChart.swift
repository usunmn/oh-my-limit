import Charts
import OhMyLimitCore
import SwiftUI

/// One line per visible quota window over the last seven days, on a 0–100% scale.
struct UsageHistoryChart: View {
    let state: AccountState
    let history: UsageHistory
    let now: Date

    private static let korean = Locale(identifier: "ko_KR")
    private static let dayFormat = Date.FormatStyle(locale: korean).weekday(.narrow)
    private static let peakFormat = Date.FormatStyle(locale: korean).weekday(.abbreviated).hour()

    var body: some View {
        let windows = Array(state.visibleWindows.prefix(Theme.historySeries.count))
        let series = windows.map { history.samples(accountID: state.id, windowID: $0.id) }
        if series.allSatisfy({ $0.count < 2 }) {
            Text("기록이 쌓이는 중이에요")
                .font(Theme.panelCaption).foregroundStyle(Theme.panelSecondary)
        } else {
            VStack(alignment: .leading, spacing: Theme.panelSmall) {
                Chart {
                    ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                        ForEach(series[index], id: \.date) { sample in
                            LineMark(x: .value("시각", sample.date),
                                     y: .value("사용률", min(sample.usedPercent, 100)),
                                     series: .value("한도", window.id))
                                .foregroundStyle(Theme.historySeries[index])
                                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
                .chartXScale(domain: now.addingTimeInterval(-UsageHistory.retention)...now)
                .chartYScale(domain: 0.0...100.0)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: Self.dayFormat, centered: true).font(Theme.panelCaption)
                    }
                }
                .chartYAxis {
                    AxisMarks(values: [0.0, 50, 100]) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            Text("\(Int(value.as(Double.self) ?? 0))%")
                        }
                        .font(Theme.panelCaption)
                    }
                }
                .chartLegend(.hidden)
                .frame(height: Theme.historyChartHeight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("최근 7일 사용량")
                .accessibilityValue(Self.peaks(windows, series))

                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                    GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading, spacing: Theme.panelSmall) {
                    ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                        HStack(spacing: Theme.panelSmall) {
                            Capsule().fill(Theme.historySeries[index]).frame(width: 10, height: 2)
                            Text(window.title).lineLimit(1)
                        }
                        .help(window.title)
                    }
                }
                .font(Theme.panelCaption)
                .foregroundStyle(Theme.panelSecondary)
                .accessibilityHidden(true)
            }
        }
    }

    /// VoiceOver reads each window's peak and when it happened instead of every point.
    private static func peaks(_ windows: [CodexQuotaWindow], _ series: [[UsageSample]]) -> String {
        var parts: [String] = []
        for (window, samples) in zip(windows, series) {
            guard let peak = samples.max(by: { $0.usedPercent < $1.usedPercent }) else { continue }
            parts.append("\(window.title) 최고 \(String(format: "%.0f", peak.usedPercent))%, "
                         + peak.date.formatted(peakFormat))
        }
        return parts.joined(separator: "; ")
    }
}
