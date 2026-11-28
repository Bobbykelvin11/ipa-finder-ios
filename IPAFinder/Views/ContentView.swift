import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var builds: BuildManager

    var body: some View {
        TabView(selection: $model.tab) {
            FindView()
                .tabItem { Label("Find", systemImage: "magnifyingglass") }
                .tag(AppModel.Tab.find)
            BuildsView()
                .tabItem { Label("Builds", systemImage: "hammer.fill") }
                .badge(builds.active.count)
                .tag(AppModel.Tab.builds)
            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(AppModel.Tab.history)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppModel.Tab.settings)
        }
    }
}
