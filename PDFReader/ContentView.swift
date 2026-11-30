import SwiftUI

struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("PDF Reader")
                .font(.largeTitle)
            Text("Placeholder")
                .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 320)
    }
}

#Preview {
    ContentView()
}
