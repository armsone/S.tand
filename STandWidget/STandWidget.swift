import SwiftUI
import WidgetKit

struct STandWidgetEntry: TimelineEntry {
    let date: Date
}

struct STandWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> STandWidgetEntry {
        STandWidgetEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (STandWidgetEntry) -> Void) {
        completion(STandWidgetEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<STandWidgetEntry>) -> Void) {
        completion(Timeline(entries: [STandWidgetEntry(date: .now)], policy: .never))
    }
}

struct STandLaunchWidgetView: View {
    var body: some View {
        accessoryIcon
            .widgetLabel("S.tand 열기")
            .containerBackground(.clear, for: .widget)
            .widgetURL(URL(string: "stand://open"))
    }

    private var accessoryIcon: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                // Outer ring matching standard Lock Screen circular widget (1.35pt single border)
                Circle()
                    .strokeBorder(Color.primary, lineWidth: 1.35)

                // STandWidgetGlyph has its own outer double ring.
                // Scale glyph and mask with normalized radius ~0.44 to remove the asset's outer ring,
                // leaving only the center stand symbol cleanly centered.
                Image("STandWidgetGlyph")
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
                    .mask(
                        Circle()
                            .size(width: side * 0.88, height: side * 0.88)
                            .offset(x: side * 0.06, y: side * 0.06)
                    )
                    .frame(width: side, height: side)
                    .widgetAccentable()
                    .unredacted()
            }
            .frame(width: side, height: side, alignment: .center)
        }
        .unredacted()
        .accessibilityLabel("S.tand 열기")
    }
}

struct STandLaunchWidget: Widget {
    // Keep this identifier distinct from the legacy widget so WidgetKit
    // doesn't reuse its cached placeholder in the gallery.
    let kind = "com.armsone.stand.launch.v2"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: STandWidgetProvider()) { _ in
            STandLaunchWidgetView()
        }
        .configurationDisplayName("S.tand 바로 열기")
        .description("잠금화면에서 S.tand를 바로 실행합니다.")
        .supportedFamilies([.accessoryCircular])
    }
}

@main
struct STandWidgetBundle: WidgetBundle {
    var body: some Widget {
        STandLaunchWidget()
    }
}
