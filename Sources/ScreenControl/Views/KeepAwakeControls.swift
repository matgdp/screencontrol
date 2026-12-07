import SwiftUI

struct KeepAwakeOptionsEditor: View {
    @Binding var options: KeepAwakeOptions
    var body: some View {
        Toggle("Keep display awake / prevent automatic screensaver", isOn: $options.keepDisplayAwake)
        Picker("Duration", selection: $options.durationMinutes) {
            ForEach(KeepAwakeOptions.durations, id: \.self) { minutes in
                Text(minutes == 0 ? "Until stopped" : "\(minutes) minutes").tag(minutes)
            }
        }
        Text("Keeps the Mac awake while idle. Display mode also requests automatic screensaver prevention. Manual Lock, Sleep, and lid closure still work. Ends when stopped, the timer finishes, or ScreenControl quits.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

struct KeepAwakeSettingsControls: View {
    @ObservedObject var store: AppStore
    @ObservedObject private var awake = KeepAwakeService.shared
    @AppStorage("keepAwake.display") private var display = true
    @AppStorage("keepAwake.duration") private var duration = 0
    private var options: Binding<KeepAwakeOptions> {
        Binding(get: { KeepAwakeOptions(keepDisplayAwake: display, durationMinutes: duration) },
                set: { display = $0.keepDisplayAwake; duration = $0.durationMinutes })
    }
    var body: some View {
        Label(awake.status, systemImage: awake.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
        if let error = awake.lastError { Text(error).foregroundStyle(.orange) }
        KeepAwakeOptionsEditor(options: options)
        HStack {
            Button(awake.isActive ? "Apply Options / Restart Timer" : "Start Keep Awake") {
                store.setKeepAwake(.enable, options: options.wrappedValue)
            }
            if awake.isActive { Button("Stop Keep Awake") { store.setKeepAwake(.disable) } }
        }
    }
}
