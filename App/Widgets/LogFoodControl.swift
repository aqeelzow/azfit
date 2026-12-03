import AppIntents
import SwiftUI
import WidgetKit

/// Control Center button that opens AZfit on quick add.
struct LogFoodControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.azfit.app.widgets.logFood") {
            ControlWidgetButton(action: LogFoodIntent()) {
                Label("Log food", systemImage: "fork.knife")
            }
        }
        .displayName("Log food")
        .description("Open AZfit to add food.")
    }
}

struct LogFoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Log food"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(WidgetLink.quickAdd))
    }
}
