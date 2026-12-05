import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            SearchView()
                .tabItem { Label("唱歌", systemImage: "mic.fill") }
            RecordingsView()
                .tabItem { Label("作品", systemImage: "music.note.list") }
            ProfileView()
                .tabItem { Label("我的", systemImage: "person.circle") }
        }
    }
}
