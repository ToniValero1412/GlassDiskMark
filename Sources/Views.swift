import SwiftUI
import AppKit

// Medidas y colores tomados de la ventana original (a 100 % de escala), con el verde cambiado por azul.
private enum Look {
    static let window = Color(red: 0.941, green: 0.941, blue: 0.941)
    static let border = Color(red: 0.62, green: 0.62, blue: 0.62)
    static let field = Color.white
    static let text = Color.black

    // Botones: degradado vertical claro → saturado con borde oscuro.
    static let buttonTop = Color(red: 0.80, green: 0.91, blue: 1.00)
    static let buttonMid = Color(red: 0.45, green: 0.72, blue: 0.98)
    static let buttonBottom = Color(red: 0.24, green: 0.56, blue: 0.93)
    static let buttonBorder = Color(red: 0.16, green: 0.40, blue: 0.72)

    // Barra de nivel de las casillas.
    static let meterTop = Color(red: 0.86, green: 0.94, blue: 1.00)
    static let meterBottom = Color(red: 0.36, green: 0.66, blue: 0.97)

    static let gap: CGFloat = 6
    static let cellGap: CGFloat = 7
    static let buttonWidth: CGFloat = 107
    static let cellWidth: CGFloat = 287
    static let rowHeight: CGFloat = 72
    static let comboHeight: CGFloat = 37
    static let headerHeight: CGFloat = 33
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct GlassDiskMarkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = BenchModel()

    var body: some Scene {
        Window(appTitle, id: "main") {
            ContentView().environmentObject(model)
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Copy") { model.copyResults() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Save (Text)…") { model.saveText() }
                    .keyboardShortcut("s")
                Button("Save (Image)…") { model.saveImage() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandMenu("Settings") {
                Picker("Profile", selection: $model.preset) {
                    ForEach(Preset.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Picker("Measure Time", selection: $model.duration) {
                    ForEach(durationChoices, id: \.self) { Text("\(Int($0)) sec").tag($0) }
                }
                Picker("Interval Time", selection: $model.interval) {
                    ForEach(intervalChoices, id: \.self) { Text("\(Int($0)) sec").tag($0) }
                }
                Divider()
                Button("Select Folder…") { model.chooseFolder() }
            }
            CommandMenu("Test") {
                Button("All") { model.startAll() }
                    .keyboardShortcut("r")
                    .disabled(model.isRunning)
                Button("Stop") { model.stop() }
                    .keyboardShortcut(".")
                    .disabled(!model.isRunning)
            }
            CommandGroup(replacing: .help) {
                Button("About \(appTitle)") { NSApp.orderFrontStandardAboutPanel(nil) }
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: BenchModel

    var body: some View {
        VStack(alignment: .leading, spacing: Look.gap) {
            HStack(alignment: .top, spacing: Look.gap) {
                CDMButton(height: Look.comboHeight + Look.headerHeight) {
                    model.isRunning ? model.stop() : model.startAll()
                } label: {
                    Text(model.isRunning ? "Stop" : "All").font(.system(size: 17, weight: .bold))
                }

                VStack(spacing: 0) {
                    comboRow
                    HStack(spacing: Look.cellGap) {
                        Text("Read (\(model.unit.rawValue))").frame(width: Look.cellWidth)
                        Text("Write (\(model.unit.rawValue))").frame(width: Look.cellWidth)
                    }
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(Look.text)
                    .frame(height: Look.headerHeight)
                }
            }

            ForEach(Array(model.specs.enumerated()), id: \.offset) { row, spec in
                HStack(spacing: Look.gap) {
                    CDMButton(height: Look.rowHeight) {
                        model.start(rows: [row])
                    } label: {
                        VStack(spacing: 4) {
                            Text(spec.title)
                            Text(spec.detail)
                        }
                        .font(.system(size: 16, weight: .bold))
                    }
                    .disabled(model.isRunning)

                    HStack(spacing: Look.cellGap) {
                        ResultCell(key: CellKey(row: row, write: false))
                        ResultCell(key: CellKey(row: row, write: true))
                    }
                }
            }

            TextField("", text: $model.comment)
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Look.text)
                .padding(.horizontal, 9)
                .frame(height: 40)
                .background(Look.field)
                .overlay(Rectangle().strokeBorder(Look.border, lineWidth: 1))
        }
        .padding(.horizontal, 13)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(Look.window)
        .preferredColorScheme(.light)
        .navigationTitle(model.windowTitle)
        .alert("Error", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var comboRow: some View {
        HStack(spacing: Look.cellGap) {
            ComboBox(text: "\(model.runs)", width: 59, items: runChoices.map { n in
                .init(title: "\(n)", checked: n == model.runs) { model.runs = n }
            })
            ComboBox(text: sizeLabel(model.sizeMiB), width: 119, items: sizeChoices.map { s in
                .init(title: sizeLabel(s), checked: s == model.sizeMiB) { model.sizeMiB = s }
            })
            ComboBox(text: model.selectedVolume?.label ?? "", width: 281, items: model.volumes.map { v in
                .init(title: v.label, checked: v.id == model.selectedVolumeID) { model.selectedVolumeID = v.id }
            } + [.init(title: "Select Folder", checked: false) { model.chooseFolder() }])
            .help(model.selectedVolume?.drive ?? "")
            ComboBox(text: model.unit.rawValue, width: 101, items: DisplayUnit.allCases.map { u in
                .init(title: u.rawValue, checked: u == model.unit) { model.unit = u }
            })
        }
        .frame(height: Look.comboHeight)
        .disabled(model.isRunning)
    }
}

// MARK: - Botón con degradado

private struct CDMButton<Label: View>: View {
    let height: CGFloat
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) { label() }
            .buttonStyle(CDMButtonStyle(height: height))
    }
}

private struct CDMButtonStyle: ButtonStyle {
    let height: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, height: height)
    }

    private struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let height: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .foregroundStyle(Look.text)
                .frame(width: Look.buttonWidth, height: height)
                .background(
                    LinearGradient(
                        stops: pressed
                            ? [.init(color: Look.buttonBottom, location: 0), .init(color: Look.buttonMid, location: 1)]
                            : [.init(color: Look.buttonTop, location: 0),
                               .init(color: Look.buttonMid, location: 0.45),
                               .init(color: Look.buttonBottom, location: 1)],
                        startPoint: .top, endPoint: .bottom)
                )
                .overlay(Rectangle().strokeBorder(Look.buttonBorder, lineWidth: 1))
                .overlay(Rectangle().inset(by: 1).strokeBorder(.white.opacity(0.45), lineWidth: 1))
                .saturation(isEnabled ? 1 : 0.35)
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Casilla de resultado

private struct ResultCell: View {
    @EnvironmentObject private var model: BenchModel
    let key: CellKey

    var body: some View {
        // SwiftUI solo muestra avisos (`.help`) sobre controles: la casilla es un botón que no hace nada.
        Button {} label: { cell }
            .buttonStyle(InertButtonStyle())
            .help(tooltip(model.results[key]))
    }

    private var cell: some View {
        let result = model.results[key]
        let isActive = model.active == key

        return ZStack(alignment: .leading) {
            Look.field
            if let result {
                LinearGradient(colors: [Look.meterTop, Look.meterBottom], startPoint: .top, endPoint: .bottom)
                    .frame(width: (Look.cellWidth - 2) * barFraction(result))
                    .animation(.easeOut(duration: 0.35), value: barFraction(result))
            }
            Text(result.map { displayValue($0, model.unit) } ?? placeholderValue(model.unit))
                .font(.system(size: 46, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Look.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 6)
        }
        .padding(1)
        .frame(width: Look.cellWidth, height: Look.rowHeight)
        .overlay(Rectangle().strokeBorder(isActive ? Look.buttonBorder : Look.border, lineWidth: isActive ? 2 : 1))
    }

    private func tooltip(_ result: TestResult?) -> String {
        var lines: [String] = []
        if let result {
            lines.append(String(format: "%.3f MB/s  [%.1f IOPS]  <%.2f us>",
                                result.megabytesPerSecond, result.iops, result.avgLatencyMicros))
        }
        if key.write, model.specs.indices.contains(key.row), model.specs[key.row].blockSize < subPageLimit {
            lines.append(subPageWriteNote)
        }
        return lines.joined(separator: "\n\n")
    }
}

/// Estilo de botón sin ninguna reacción visual al pulsarlo.
private struct InertButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// En Apple Silicon, macOS trabaja con páginas de 16 KB: una escritura sin caché más pequeña
/// obliga a leer, modificar y reescribir la página entera.
private let subPageLimit = 16 << 10
private let subPageWriteNote = """
En Mac con chip Apple esta cifra sale baja por macOS, no por el disco: \
el sistema usa páginas de 16 KB y, para escribir 4 KB sin caché, lee la página \
entera, la modifica y la vuelve a escribir (unas 4 veces más trabajo). \
Para ver el rendimiento aleatorio real del SSD, usa el perfil Settings → Profile → macOS (16K).
"""

// MARK: - Desplegable de estilo Windows (se abre como menú nativo de macOS)

private struct ComboBox: View {
    struct Item {
        let title: String
        let checked: Bool
        let action: () -> Void
    }

    let text: String
    let width: CGFloat
    let items: [Item]
    @StateObject private var box = FrameBox()
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: popUp) {
            HStack(spacing: 4) {
                Text(text)
                    .font(.system(size: 20))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(Color(white: 0.35))
            }
            .foregroundStyle(isEnabled ? Look.text : Color(white: 0.5))
            .padding(.leading, 9)
            .padding(.trailing, 8)
            .frame(width: width, height: Look.comboHeight)
            .background(Look.field)
            .overlay(Rectangle().strokeBorder(Look.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { box.rect = geo.frame(in: .global) }
                .onChange(of: geo.frame(in: .global)) { _, new in box.rect = new }
        })
    }

    private func popUp() {
        let frame = box.rect
        guard let view = NSApp.keyWindow?.contentView ?? NSApp.windows.first?.contentView else { return }
        let menu = NSMenu()
        menu.font = NSFont.systemFont(ofSize: 14)
        menu.minimumWidth = width
        for item in items {
            let menuItem = ClosureMenuItem(title: item.title, handler: item.action)
            menuItem.state = item.checked ? .on : .off
            menu.addItem(menuItem)
        }
        let y = view.isFlipped ? frame.maxY + 1 : view.bounds.height - frame.maxY - 1
        menu.popUp(positioning: nil, at: NSPoint(x: frame.minX, y: y), in: view)
    }
}

/// Guarda la posición del desplegable sin redibujar la vista.
private final class FrameBox: ObservableObject {
    var rect: CGRect = .zero
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) no se usa") }

    @objc private func fire() { handler() }
}
