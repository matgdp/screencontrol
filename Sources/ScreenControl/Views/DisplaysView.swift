import SwiftUI

struct DisplaysView: View {
    @ObservedObject var store: AppStore
    @State private var draft: [DisplayInfo] = []
    @State private var name = "My display setup"
    @State private var editingID: UUID?
    @State private var selectedID: String?
    @State private var deleting: DisplayLayout?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Display arrangements").font(.largeTitle.bold())
                        Text("Place your screens where they sit in front of you.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Capture Connected Displays", systemImage: "arrow.clockwise") { capture() }
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("ARRANGEMENT").font(.caption).foregroundStyle(.secondary)
                        ArrangementCanvas(displays: $draft, selectedID: $selectedID)
                            .frame(height: 260)
                        HStack {
                            Text("Drag a screen to arrange it. Edges snap together.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let selectedID, let index = draft.firstIndex(where: { $0.id == selectedID }) {
                                Button(draft[index].isMain ? "Primary Display" : "Make Primary") {
                                    for i in draft.indices { draft[i].isMain = draft[i].id == selectedID }
                                }.disabled(draft[index].isMain)
                            }
                        }
                    }.padding(10)
                }
                HStack {
                    TextField("Setup name", text: $name).textFieldStyle(.roundedBorder)
                    Button(editingID == nil ? "Save Setup" : "Update Setup") { store.saveDisplayLayout(name: name, displays: draft, replacing: editingID) }
                        .disabled(draft.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if editingID != nil {
                        Button("Save Copy") { store.saveDisplayLayout(name: name + " Copy", displays: draft) }
                    }
                    Button("Apply…") {
                        do { try store.previewDisplays(draft) } catch { store.error = error.localizedDescription }
                    }.buttonStyle(.borderedProminent).disabled(draft.isEmpty || store.trialSeconds > 0 || store.isRunning)
                }
                Text("Apply starts a 15-second trial. Keep accepts the arrangement; otherwise your previous positions return automatically.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Saved setups").font(.title2.bold())
                if store.configuration.displayLayouts.isEmpty {
                    Text("Capture your connected displays, arrange them above, and save your first setup.").foregroundStyle(.secondary)
                }
                ForEach(store.configuration.displayLayouts) { layout in
                    HStack {
                        Image(systemName: "display.2").font(.title2).foregroundStyle(.tint)
                        VStack(alignment: .leading) {
                            Text(layout.name).font(.headline)
                            Text(layout.displays.map(\.name).joined(separator: " + ")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Edit") { draft = layout.displays; name = layout.name; editingID = layout.id; selectedID = draft.first?.id }
                        Button("Apply…") { do { try store.previewDisplays(layout.displays) } catch { store.error = error.localizedDescription } }
                            .disabled(store.trialSeconds > 0 || store.isRunning)
                        Button(role: .destructive) { deleting = layout } label: { Image(systemName: "trash") }.help("Delete setup")
                    }.padding(12).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                }
            }.padding(24)
        }
        .onAppear { if draft.isEmpty { capture() } }
        .confirmationDialog("Delete \(deleting?.name ?? "setup") and its actions?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Setup", role: .destructive) { if let deleting { store.removeDisplay(deleting.id); if editingID == deleting.id { capture() } }; deleting = nil }
        }
    }
    private func capture() { store.refresh(); draft = store.connected; editingID = nil; name = "My display setup"; selectedID = draft.first?.id }
}

struct ArrangementCanvas: View {
    @Binding var displays: [DisplayInfo]
    @Binding var selectedID: String?
    @State private var dragOrigin: Frame?
    @State private var dragBounds: CGRect?
    private let colors: [Color] = [.orange, .blue, .purple, .green, .pink, .cyan]
    var body: some View {
        GeometryReader { geometry in
            let bounds = displays.map(\.frame.rect).reduce(CGRect.null) { $0.union($1) }
            let usable = dragBounds ?? (bounds.isNull ? CGRect(x: 0, y: 0, width: 1920, height: 1080) : bounds)
            let scale = min((geometry.size.width - 70) / max(usable.width, 1), (geometry.size.height - 70) / max(usable.height, 1))
            let offset = CGPoint(x: (geometry.size.width - usable.width * scale) / 2 - usable.minX * scale,
                                 y: (geometry.size.height - usable.height * scale) / 2 - usable.minY * scale)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(0.4))
                ForEach(Array(displays.enumerated()), id: \.element.id) { index, display in
                    let color = colors[index % colors.count]
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.18))
                        RoundedRectangle(cornerRadius: 5).stroke(color, lineWidth: selectedID == display.id ? 3 : 1)
                        if display.isMain { RoundedRectangle(cornerRadius: 2).fill(color).frame(height: 5).padding(.horizontal, 5).padding(.top, 3) }
                        VStack(spacing: 4) {
                            Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display").font(.title3)
                            Text(display.name).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.5)
                            Text("\(Int(display.frame.width)) × \(Int(display.frame.height))").font(.system(size: 9)).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(6)
                    }
                    .frame(width: max(display.frame.width * scale, 20), height: max(display.frame.height * scale, 20))
                    .position(x: display.frame.rect.midX * scale + offset.x, y: display.frame.rect.midY * scale + offset.y)
                    .onTapGesture { selectedID = display.id }
                    .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                        selectedID = display.id
                        if dragOrigin == nil { dragOrigin = display.frame; dragBounds = usable }
                        if let origin = dragOrigin {
                            displays[index].frame.x = origin.x + value.translation.width / scale
                            displays[index].frame.y = origin.y + value.translation.height / scale
                        }
                    }.onEnded { _ in
                        displays[index].frame = ArrangementGeometry.snapped(displays[index].frame, to: displays.filter { $0.id != display.id }.map(\.frame))
                        dragOrigin = nil
                        dragBounds = nil
                    })
                    .accessibilityLabel("\(display.name)\(display.isMain ? ", primary display" : "")")
                }
                if displays.isEmpty { Text("No displays captured").foregroundStyle(.secondary).frame(width: geometry.size.width, height: geometry.size.height) }
            }.clipped()
        }
    }
}
