// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import Charts
import SwiftUI

/// La macchina del computer: processore, memoria, scheda grafica e disco,
/// coi numeri di adesso e l'andamento. In sola lettura.
struct MachineView: View {
    let session: SessionClient

    @State private var part = PhoneMachinePart.cpu

    var body: some View {
        Page(title: AppSection.machine.title, subtitle: "Il tuo computer, adesso") {
            GlassPicker(options: PhoneMachinePart.allCases.map { ($0, short($0)) }, selection: $part)
                .frame(maxWidth: 480)
        } content: {
            LinkCard(session: session)
            if session.isLinked {
                MachinePartView(part: part, session: session).id(part)
            }
        }
    }

    private func short(_ part: PhoneMachinePart) -> String {
        switch part {
        case .cpu, .memory, .disk: return part.title
        case .gpu: return "Grafica"
        }
    }
}

private struct MachinePartView: View {
    let part: PhoneMachinePart
    let session: SessionClient

    private struct Reading {
        let sections: [PhoneMachineSection]
        let figures: PhoneMachineFigures?
    }

    @Environment(\.horizontalSizeClass) private var width
    @State private var live: Live<Reading>

    init(part: PhoneMachinePart, session: SessionClient) {
        self.part = part
        self.session = session
        _live = State(initialValue: Live {
            try await session.read("machine.get", ["part": .string(part.rawValue)]) { result in
                PhoneMachineReading.parse(result).map {
                    Reading(sections: $0.sections, figures: SessionResults.figures(from: result))
                }
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if session.isOpen || live.value != nil {
                LiveContent(live: live) { reading in
                    if let figures = reading.figures { numbers(figures) }
                    // Le righe del computer dicono anche quello che i numeri
                    // non portano: i processi, gli avvisi.
                    FullGrid(count: reading.sections.count, minimum: 300) {
                        ForEach(Array(reading.sections.enumerated()), id: \.offset) { _, section in
                            GlassSection(title: section.title) {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                                        Text(line).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .task(id: session.isOpen) { if session.isOpen { await live.follow() } }
    }

    @ViewBuilder private func numbers(_ figures: PhoneMachineFigures) -> some View {
        if !figures.gauges.isEmpty || !figures.facts.isEmpty {
            GlassSection(title: part.title, symbol: AppSection.machine.icon) {
                if width == .compact || figures.gauges.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 16)], spacing: 18) {
                        gauges(figures)
                    }
                    if !figures.facts.isEmpty {
                        GlassDivider()
                        facts(figures)
                    }
                } else {
                    // Dove c'è posto gli anelli e i numeri stanno accanto.
                    HStack(spacing: 28) {
                        HStack(spacing: 24) { gauges(figures) }.fixedSize()
                        if !figures.facts.isEmpty {
                            Rectangle().fill(.white.opacity(0.1)).frame(width: 1, height: 112).accessibilityHidden(true)
                        }
                        facts(figures)
                    }
                }
            }
        }
        // Misure diverse, un grafico ciascuna: mai due scale insieme.
        FullGrid(count: figures.series.count, minimum: 340) {
            ForEach(Array(figures.series.enumerated()), id: \.offset) { _, series in TrendCard(series: series) }
        }
    }

    private func gauges(_ figures: PhoneMachineFigures) -> some View {
        ForEach(Array(figures.gauges.enumerated()), id: \.offset) { _, gauge in Ring(gauge: gauge) }
    }

    private func facts(_ figures: PhoneMachineFigures) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 16, alignment: .topLeading)], spacing: 14) {
            ForEach(Array(figures.facts.enumerated()), id: \.offset) { _, fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.label).font(.caption).foregroundStyle(.secondary)
                    Text(fact.value).font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Quanto è pieno, in un anello.
private struct Ring: View {
    let gauge: PhoneMachineFigures.Gauge

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: gauge.percent / 100)
                    .stroke(
                        gauge.percent >= 90 ? AnyShapeStyle(Neon.red) : AnyShapeStyle(Neon.warm),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(gauge.text)
                    .font(.headline)
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
                    .padding(16)
            }
            .frame(width: 112, height: 112)
            Text(gauge.label).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(gauge.label), \(gauge.text)")
    }
}

/// L'andamento di una misura. Toccando si legge il valore di quel momento.
private struct TrendCard: View {
    let series: PhoneMachineFigures.Series

    @State private var touched: Int?

    /// Il punto toccato, o l'ultimo.
    private var shown: Int {
        guard let touched else { return series.values.count - 1 }
        return min(max(0, touched), series.values.count - 1)
    }

    private var top: Double {
        series.unit == "%" ? 100 : max(1, (series.values.max() ?? 1) * 1.15)
    }

    var body: some View {
        GlassSection(title: series.label, symbol: "chart.xyaxis.line") {
            Text(number(series.values[shown])).font(.title2.bold()).monospacedDigit()
        } content: {
            Chart {
                ForEach(Array(series.values.enumerated()), id: \.offset) { index, value in
                    AreaMark(x: .value("Momento", index), y: .value(series.label, value))
                        .foregroundStyle(LinearGradient(
                            colors: [Neon.orange.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Momento", index), y: .value(series.label, value))
                        .foregroundStyle(Neon.orange)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if touched != nil {
                    RuleMark(x: .value("Momento", shown)).foregroundStyle(.white.opacity(0.35))
                }
                PointMark(x: .value("Momento", shown), y: .value(series.label, series.values[shown]))
                    .foregroundStyle(Neon.orange)
                    .symbolSize(70)
            }
            .chartXSelection(value: $touched)
            .chartYScale(domain: 0...top)
            .chartXScale(domain: 0...(series.values.count - 1))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(.white.opacity(0.1))
                    AxisValueLabel().foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(height: 150)
            HStack {
                Text("Prima")
                Spacer()
                Text("Adesso")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func number(_ value: Double) -> String {
        let rounded = value.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "it")))
        return series.unit.isEmpty ? rounded : "\(rounded) \(series.unit)"
    }
}
#endif
