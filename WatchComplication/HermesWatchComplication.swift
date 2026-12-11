import SwiftUI
import WidgetKit

private struct OpenHQEntry: TimelineEntry { let date: Date }
private struct OpenHQProvider: TimelineProvider {
    func placeholder(in context: Context) -> OpenHQEntry { .init(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (OpenHQEntry) -> Void) { completion(.init(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<OpenHQEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: .now)], policy: .never))
    }
}

@main struct HermesWatchComplication: Widget {
    let kind = "HermesWatchOpen"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: OpenHQProvider()) { _ in
            OpenHQFace().widgetURL(URL(string: "hermeshq-watch://bots"))
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Hermes HQ")
        .description("Open your bots.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

private struct OpenHQFace: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        switch family {
        case .accessoryInline:
            Label("Hermes HQ", systemImage: "bubble.left.and.bubble.right")
        case .accessoryRectangular:
            Label("Hermes HQ", systemImage: "bubble.left.and.bubble.right.fill").font(.headline)
        case .accessoryCorner:
            Image(systemName: "bubble.left.and.bubble.right.fill").widgetLabel { Text("HQ") }
        default:
            Image(systemName: "bubble.left.and.bubble.right.fill").font(.title2)
        }
    }
}
