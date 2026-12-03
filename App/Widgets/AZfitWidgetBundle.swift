import SwiftUI
import WidgetKit

@main
struct AZfitWidgetBundle: WidgetBundle {
    var body: some Widget {
        CaloriesWidget()
        WorkoutWidget()
        TodayWidget()
        LogFoodControl()
        WorkoutLiveActivity()
    }
}
