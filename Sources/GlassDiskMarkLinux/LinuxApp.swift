import CGtk
import Foundation
import GlassDiskMarkCore

let appID = "io.github.tonivalero1412.GlassDiskMark"

/// Opciones de arranque de la ventana (`glassdiskmark --dir /media/usuario/USB`, etc.).
struct LaunchOptions {
    var directory: URL?
    var sizeMiB: Int?
    var runs: Int?
    var duration: Double?
    var preset: Preset?
    /// Para pruebas y capturas del README: guarda la ventana en PNG y sale.
    var screenshot: String?
    /// Con --screenshot: lanza todas las pruebas y hace la captura al terminar.
    var autorun = false

    init(_ args: [String]) {
        func value(_ name: String) -> String? {
            guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
            return args[index + 1]
        }
        directory = value("--dir").map { URL(fileURLWithPath: $0, isDirectory: true) }
        sizeMiB = value("--size").flatMap(Int.init)
        runs = value("--runs").flatMap(Int.init)
        duration = value("--duration").flatMap(Double.init)
        preset = value("--preset").flatMap(Preset.init(cliName:))
        screenshot = value("--screenshot")
        autorun = args.contains("--autorun")
    }
}

/// La ventana de GlassDiskMark en GTK 4, con el mismo aspecto y comportamiento que la de Mac.
final class LinuxApp {
    private let app: UnsafeMutablePointer<GtkApplication>
    private let options: LaunchOptions
    private var window: Widget?

    // Estado (el mismo que BenchModel en Mac).
    private var volumes: [VolumeOption] = []
    private var customFolder: VolumeOption?
    private var selectedVolumeID = ""
    private var sizeMiB = 1024
    private var runs = 3
    private var duration = 5.0
    private var interval = 1.0
    private var unit: DisplayUnit = .mbps
    private var preset: Preset = .nvme
    private var results: [CellKey: TestResult] = [:]
    private var active: CellKey?
    private var isRunning = false
    private var token: CancelToken?
    private var current: DiskBenchmark?
    private var lastRunDate: Date?

    // Controles.
    private var allButton: Widget!
    private var allLabel: Widget!
    private var rowButtons: [Widget] = []
    private var rowLabels: [Widget] = []
    private var cells: [CellKey: Widget] = [:]
    private var readHeader: Widget!
    private var writeHeader: Widget!
    private var combos: [String: (button: Widget, label: Widget)] = [:]
    private var comboWidths: [String: Int32] = [:]
    private var commentEntry: Widget!
    private var actions: [String: OpaquePointer] = [:]

    private var specs: [TestSpec] { preset.specs }
    private var selectedVolume: VolumeOption? { volumes.first { $0.id == selectedVolumeID } }

    init(options: LaunchOptions) {
        self.options = options
        g_set_application_name("GlassDiskMark")
        app = gtk_application_new(appID, GApplicationFlags(rawValue: 0))
        sizeMiB = options.sizeMiB ?? sizeMiB
        runs = options.runs ?? runs
        duration = options.duration ?? duration
        preset = options.preset ?? preset
        if let directory = options.directory { customFolder = folderVolume(directory) }

        connect(raw(app), "startup") { [unowned self] in self.startup() }
        connect(raw(app), "activate") { [unowned self] in self.activate() }
        connect(raw(app), "shutdown") { [unowned self] in self.shutdown() }
    }

    func run() -> Int32 {
        g_application_run(cast(app), 0, nil)
    }

    // MARK: - Arranque

    private func startup() {
        // GTK aplica el idioma del sistema, también a los números: en español saldría "2428,14".
        // Las cifras y el informe van con punto, como en Mac y en CrystalDiskMark.
        setlocale(LC_NUMERIC, "C")
        gdm_force_light_theme()
        gdm_install_css(Look.css)
        gtk_window_set_default_icon_name(appID)
        makeActions()
        gtk_application_set_menubar(app, makeMenuBar())

        if let customFolder { selectedVolumeID = customFolder.id }
        refreshVolumes()
        // Limpia restos de pruebas interrumpidas por un cierre forzado, sin bloquear la ventana.
        let directories = volumes.map(\.testDirectory)
        Thread.detachNewThread { DiskBenchmark.removeOrphans(in: directories) }
    }

    private func activate() {
        if let window {
            gtk_window_present(cast(window))
            return
        }
        let window = makeWindow()
        self.window = window
        updateAll()
        gtk_window_present(cast(window))

        if let path = options.screenshot {
            if options.autorun {
                afterDelay(milliseconds: 300) { self.startAll() }
            } else {
                afterDelay(milliseconds: 800) { self.saveScreenshot(path) }
            }
        }
    }

    private func shutdown() {
        token?.cancel()
        current?.cleanup()
    }

    // MARK: - Acciones y menús

    private func makeActions() {
        actions["copy"] = addAction(app, "copy") { [unowned self] in copyResults() }
        actions["save-text"] = addAction(app, "save-text") { [unowned self] in saveText() }
        actions["save-image"] = addAction(app, "save-image") { [unowned self] in saveImage() }
        actions["quit"] = addAction(app, "quit") { [unowned self] in g_application_quit(cast(app)) }
        actions["run-all"] = addAction(app, "run-all") { [unowned self] in startAll() }
        actions["stop"] = addAction(app, "stop") { [unowned self] in stop() }
        actions["choose-folder"] = addAction(app, "choose-folder") { [unowned self] in chooseFolder() }
        actions["about"] = addAction(app, "about") { [unowned self] in
            gdm_show_about(window.map { cast($0) }, "GlassDiskMark", "\(appVersion) \(appArch)",
                           "Medidor de velocidad de disco",
                           "https://github.com/ToniValero1412/GlassDiskMark", appID)
        }

        actions["profile"] = addChoiceAction(app, "profile", initial: preset.cliName) { [unowned self] value in
            guard let preset = Preset(cliName: value), preset != self.preset else { return }
            self.preset = preset
            results = [:]
            updateAll()
        }
        actions["duration"] = addChoiceAction(app, "duration", initial: "\(Int(duration))") { [unowned self] value in
            duration = Double(value) ?? duration
        }
        actions["interval"] = addChoiceAction(app, "interval", initial: "\(Int(interval))") { [unowned self] value in
            interval = Double(value) ?? interval
        }
        actions["runs"] = addChoiceAction(app, "runs", initial: "\(runs)") { [unowned self] value in
            runs = Int(value) ?? runs
            updateCombos()
        }
        actions["size"] = addChoiceAction(app, "size", initial: "\(sizeMiB)") { [unowned self] value in
            sizeMiB = Int(value) ?? sizeMiB
            updateCombos()
        }
        actions["volume"] = addChoiceAction(app, "volume", initial: selectedVolumeID) { [unowned self] value in
            selectedVolumeID = value
            updateCombos()
        }
        actions["unit"] = addChoiceAction(app, "unit", initial: unit.rawValue) { [unowned self] value in
            unit = DisplayUnit(rawValue: value) ?? unit
            updateAll()
        }
        setEnabled(actions["stop"]!, false)

        setAccelerators(app, "app.copy", ["<Shift><Control>c"])
        setAccelerators(app, "app.save-text", ["<Control>s"])
        setAccelerators(app, "app.save-image", ["<Shift><Control>s"])
        setAccelerators(app, "app.run-all", ["<Control>r"])
        setAccelerators(app, "app.stop", ["<Control>period", "Escape"])
        setAccelerators(app, "app.quit", ["<Control>q"])
    }

    private func makeMenuBar() -> UnsafeMutablePointer<GMenuModel> {
        let file = Menu()
        file.item("Copy", "app.copy")
        file.item("Save (Text)…", "app.save-text")
        file.item("Save (Image)…", "app.save-image")
        let quit = Menu()
        quit.item("Quit", "app.quit")
        file.section(quit)

        let settings = Menu()
        let profiles = Menu()
        for preset in Preset.allCases { profiles.choice(preset.rawValue, "app.profile", preset.cliName) }
        settings.section(profiles, label: "Profile")
        let times = Menu()
        let measure = Menu()
        for d in durationChoices { measure.choice("\(Int(d)) sec", "app.duration", "\(Int(d))") }
        let pause = Menu()
        for i in intervalChoices { pause.choice("\(Int(i)) sec", "app.interval", "\(Int(i))") }
        times.submenu("Measure Time", measure)
        times.submenu("Interval Time", pause)
        settings.section(times)
        let folder = Menu()
        folder.item("Select Folder…", "app.choose-folder")
        settings.section(folder)

        let test = Menu()
        test.item("All", "app.run-all")
        test.item("Stop", "app.stop")

        let help = Menu()
        help.item("About \(appTitle)", "app.about")

        let bar = Menu()
        bar.submenu("File", file)
        bar.submenu("Settings", settings)
        bar.submenu("Test", test)
        bar.submenu("Help", help)
        return bar.model
    }

    // MARK: - Ventana

    private func makeWindow() -> Widget {
        let window = gtk_application_window_new(app)!
        gtk_window_set_title(cast(window), appTitle)
        gtk_window_set_resizable(cast(window), 0)
        gtk_application_window_set_show_menubar(cast(window), 1)
        gtk_widget_add_css_class(window, "gdm-window")

        let content = box(vertical: true, spacing: Look.gap)
        gtk_widget_add_css_class(content, "gdm-content")
        gtk_widget_set_margin_top(content, 12)
        gtk_widget_set_margin_bottom(content, 10)
        gtk_widget_set_margin_start(content, 13)
        gtk_widget_set_margin_end(content, 13)

        // Fila de arriba: All, desplegables y cabeceras.
        let top = box(vertical: false, spacing: Look.gap)
        (allButton, allLabel) = blueButton(height: Look.comboHeight + Look.headerHeight)
        gtk_widget_add_css_class(allButton, "gdm-all")
        connect(raw(allButton), "clicked") { [unowned self] in isRunning ? stop() : startAll() }
        gtk_box_append(cast(top), allButton)

        let right = box(vertical: true, spacing: 0)
        let comboRow = box(vertical: false, spacing: Look.cellGap)
        gtk_widget_set_size_request(comboRow, -1, Look.comboHeight)
        for (name, width) in [("runs", 59), ("size", 119), ("volume", 281), ("unit", 101)] as [(String, Int32)] {
            let combo = makeCombo(width: width)
            combos[name] = combo
            comboWidths[name] = width
            gtk_box_append(cast(comboRow), combo.button)
        }
        makeComboMenus()
        makeVolumeMenu()
        // La lista de discos se rehace cada vez que se abre, por si se ha conectado uno nuevo.
        let volumeButton = combos["volume"]!.button
        let data = Unmanaged.passUnretained(self).toOpaque()
        gtk_menu_button_set_create_popup_func(opaque(volumeButton), { _, data in
            Unmanaged<LinuxApp>.fromOpaque(data!).takeUnretainedValue().refreshVolumes()
        }, data, nil)
        gtk_box_append(cast(right), comboRow)

        let headers = box(vertical: false, spacing: Look.cellGap)
        gtk_widget_set_size_request(headers, -1, Look.headerHeight)
        readHeader = header()
        writeHeader = header()
        gtk_box_append(cast(headers), readHeader)
        gtk_box_append(cast(headers), writeHeader)
        gtk_box_append(cast(right), headers)
        gtk_box_append(cast(top), right)
        gtk_box_append(cast(content), top)

        // Una fila por prueba: botón y dos casillas (lectura y escritura).
        for row in 0..<specs.count {
            let line = box(vertical: false, spacing: Look.gap)
            let (button, label) = blueButton(height: Look.rowHeight)
            connect(raw(button), "clicked") { [unowned self] in start(rows: [row]) }
            rowButtons.append(button)
            rowLabels.append(label)
            gtk_box_append(cast(line), button)

            let pair = box(vertical: false, spacing: Look.cellGap)
            for write in [false, true] {
                let key = CellKey(row: row, write: write)
                let cell = gtk_drawing_area_new()!
                gtk_drawing_area_set_content_width(cast(cell), Look.cellWidth)
                gtk_drawing_area_set_content_height(cast(cell), Look.rowHeight)
                setDrawFunction(cell) { [unowned self] cairo, width, height in
                    drawCell(key, cairo, width, height)
                }
                cells[key] = cell
                gtk_box_append(cast(pair), cell)
            }
            gtk_box_append(cast(line), pair)
            gtk_box_append(cast(content), line)
        }

        commentEntry = gtk_entry_new()!
        gtk_widget_add_css_class(commentEntry, "gdm-comment")
        gtk_widget_set_size_request(commentEntry, -1, 40)
        gtk_box_append(cast(content), commentEntry)

        gtk_window_set_child(cast(window), content)
        return window
    }

    private func box(vertical: Bool, spacing: Int32) -> Widget {
        gtk_box_new(vertical ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL, spacing)!
    }

    private func blueButton(height: Int32) -> (Widget, Widget) {
        let button = gtk_button_new()!
        let label = gtk_label_new("")!
        gtk_label_set_justify(opaque(label), GTK_JUSTIFY_CENTER)
        gtk_button_set_child(cast(button), label)
        gtk_widget_add_css_class(button, "gdm-btn")
        gtk_widget_set_size_request(button, Look.buttonWidth, height)
        gtk_widget_set_focus_on_click(button, 0)
        gtk_widget_set_valign(button, GTK_ALIGN_START)
        return (button, label)
    }

    /// Desplegable de estilo Windows: un botón con el valor y una flecha, que abre un menú.
    private func makeCombo(width: Int32) -> (button: Widget, label: Widget) {
        let button = gtk_menu_button_new()!
        gtk_widget_add_css_class(button, "gdm-combo")
        gtk_widget_set_size_request(button, width, Look.comboHeight)
        let inner = box(vertical: false, spacing: 4)
        let label = gtk_label_new("")!
        gtk_label_set_xalign(opaque(label), 0)
        // Sin esto, un texto largo (una ruta) ensancharía el desplegable y la ventana: con un
        // ancho máximo mínimo, manda el tamaño del botón. El recorte fino lo hace
        // gdm_label_set_fitted_text; el de GTK queda solo como red de seguridad.
        gtk_label_set_ellipsize(opaque(label), PANGO_ELLIPSIZE_END)
        gtk_label_set_max_width_chars(opaque(label), 1)
        gtk_widget_set_hexpand(label, 1)
        let arrow = gtk_image_new_from_icon_name("pan-down-symbolic")!
        gtk_box_append(cast(inner), label)
        gtk_box_append(cast(inner), arrow)
        gtk_menu_button_set_child(opaque(button), inner)
        gtk_widget_set_focus_on_click(button, 0)
        return (button, label)
    }

    private func header() -> Widget {
        let label = gtk_label_new("")!
        gtk_widget_add_css_class(label, "gdm-header")
        gtk_widget_set_size_request(label, Look.cellWidth, -1)
        return label
    }

    // MARK: - Actualizar la ventana

    private func updateAll() {
        guard window != nil else { return }
        for (row, spec) in specs.enumerated() where row < rowLabels.count {
            gtk_label_set_text(opaque(rowLabels[row]), "\(spec.title)\n\(spec.detail)")
        }
        gtk_label_set_text(opaque(allLabel), isRunning ? "Stop" : "All")
        gtk_label_set_text(opaque(readHeader), "Read (\(unit.rawValue))")
        gtk_label_set_text(opaque(writeHeader), "Write (\(unit.rawValue))")
        updateCombos()
        for key in cells.keys { updateCell(key) }
    }

    /// Menús de los desplegables fijos. Se crean una sola vez: cambiar el menú desde la propia
    /// acción que lo ha elegido destruiría el menú mientras GTK todavía lo usa.
    private func makeComboMenus() {
        let runsMenu = Menu()
        for n in runChoices { runsMenu.choice("\(n)", "app.runs", "\(n)") }
        gtk_menu_button_set_menu_model(opaque(combos["runs"]!.button), runsMenu.model)

        let sizeMenu = Menu()
        for s in sizeChoices { sizeMenu.choice(sizeLabel(s), "app.size", "\(s)") }
        gtk_menu_button_set_menu_model(opaque(combos["size"]!.button), sizeMenu.model)

        let unitMenu = Menu()
        for u in DisplayUnit.allCases { unitMenu.choice(u.rawValue, "app.unit", u.rawValue) }
        gtk_menu_button_set_menu_model(opaque(combos["unit"]!.button), unitMenu.model)
    }

    /// Menú de discos: se rehace al abrirlo (por si se ha conectado uno) y al terminar una prueba.
    private func makeVolumeMenu() {
        guard let volumeCombo = combos["volume"] else { return }
        let volumeMenu = Menu()
        let list = Menu()
        for v in volumes { list.choice(v.label, "app.volume", v.id) }
        volumeMenu.section(list)
        let folder = Menu()
        folder.item("Select Folder", "app.choose-folder")
        volumeMenu.section(folder)
        gtk_menu_button_set_menu_model(opaque(volumeCombo.button), volumeMenu.model)
    }

    /// Texto de los desplegables (solo el texto: los menús no se tocan aquí).
    private func updateCombos() {
        guard let runsCombo = combos["runs"], let sizeCombo = combos["size"],
              let volumeCombo = combos["volume"], let unitCombo = combos["unit"] else { return }
        gtk_label_set_text(opaque(runsCombo.label), "\(runs)")
        gtk_label_set_text(opaque(sizeCombo.label), sizeLabel(sizeMiB))
        // Espacio para el texto: el ancho del botón menos márgenes, separación y flecha.
        let available = (comboWidths["volume"] ?? 281) - 41
        gdm_label_set_fitted_text(volumeCombo.label, selectedVolume?.name ?? "", selectedVolume?.usage, available)
        let tooltip = [selectedVolume?.label, selectedVolume?.drive].compactMap { $0 }.joined(separator: "\n")
        gtk_widget_set_tooltip_text(volumeCombo.button, tooltip.isEmpty ? nil : tooltip)
        gtk_label_set_text(opaque(unitCombo.label), unit.rawValue)
    }

    private func updateCell(_ key: CellKey) {
        guard let cell = cells[key] else { return }
        gtk_widget_set_tooltip_text(cell, results[key].map(resultSummary))
        gtk_widget_queue_draw(cell)
    }

    private func setStatus(_ text: String?) {
        guard let window else { return }
        gtk_window_set_title(cast(window), text.map { "\(appTitle) - \($0)" } ?? appTitle)
    }

    private func setRunning(_ running: Bool) {
        isRunning = running
        gtk_label_set_text(opaque(allLabel), running ? "Stop" : "All")
        for button in rowButtons { gtk_widget_set_sensitive(button, running ? 0 : 1) }
        for combo in combos.values { gtk_widget_set_sensitive(combo.button, running ? 0 : 1) }
        for name in ["run-all", "profile", "duration", "interval", "runs", "size", "volume", "unit", "choose-folder"] {
            setEnabled(actions[name]!, !running)
        }
        setEnabled(actions["stop"]!, running)
    }

    /// Casilla de resultado: fondo blanco, barra de nivel en degradado y el número a la derecha.
    private func drawCell(_ key: CellKey, _ cr: OpaquePointer, _ width: Double, _ height: Double) {
        cairo_set_source_rgb(cr, 1, 1, 1)
        cairo_paint(cr)

        let result = results[key]
        if let result {
            let gradient = cairo_pattern_create_linear(0, 1, 0, height - 1)
            cairo_pattern_add_color_stop_rgb(gradient, 0, Look.meterTop.0, Look.meterTop.1, Look.meterTop.2)
            cairo_pattern_add_color_stop_rgb(gradient, 1, Look.meterBottom.0, Look.meterBottom.1, Look.meterBottom.2)
            cairo_set_source(cr, gradient)
            cairo_rectangle(cr, 1, 1, (width - 2) * barFraction(result), height - 2)
            cairo_fill(cr)
            cairo_pattern_destroy(gradient)
        }

        let text = result.map { displayValue($0, unit) } ?? placeholderValue(unit)
        let layout = pango_cairo_create_layout(cr)!
        var textWidth: Int32 = 0
        var textHeight: Int32 = 0
        gdm_layout_set_font(layout, 46)
        pango_layout_set_text(layout, text, -1)
        pango_layout_get_pixel_size(layout, &textWidth, &textHeight)
        let available = width - 14
        if Double(textWidth) > available {   // como minimumScaleFactor(0.5) en Mac
            gdm_layout_set_font(layout, max(23, 46 * available / Double(textWidth)))
            pango_layout_get_pixel_size(layout, &textWidth, &textHeight)
        }
        cairo_set_source_rgb(cr, 0, 0, 0)
        cairo_move_to(cr, width - 7 - Double(textWidth), (height - Double(textHeight)) / 2)
        pango_cairo_show_layout(cr, layout)
        g_object_unref(UnsafeMutableRawPointer(layout))

        if active == key {
            cairo_set_source_rgb(cr, Look.activeBorder.0, Look.activeBorder.1, Look.activeBorder.2)
            cairo_set_line_width(cr, 2)
            cairo_rectangle(cr, 1, 1, width - 2, height - 2)
        } else {
            cairo_set_source_rgb(cr, Look.border.0, Look.border.1, Look.border.2)
            cairo_set_line_width(cr, 1)
            cairo_rectangle(cr, 0.5, 0.5, width - 1, height - 1)
        }
        cairo_stroke(cr)
    }

    // MARK: - Discos

    private func refreshVolumes() {
        var list = listVolumes()
        if let customFolder { list.append(customFolder) }
        volumes = list
        if selectedVolume == nil { selectedVolumeID = list.first?.id ?? "" }
        if let action = actions["volume"] { setChoice(action, selectedVolumeID) }
        makeVolumeMenu()
        updateCombos()
    }

    private func chooseFolder() {
        guard let window else { return }
        choosePath(save: nil, parent: window, title: "Select a folder for the test file") { [unowned self] path in
            guard let path else { return }
            let folder = folderVolume(URL(fileURLWithPath: path, isDirectory: true))
            customFolder = folder
            selectedVolumeID = folder.id
            refreshVolumes()
        }
    }

    // MARK: - Pruebas

    private func startAll() { start(rows: Array(specs.indices)) }

    /// Ejecuta las filas indicadas: primero todas las lecturas y luego todas las escrituras.
    private func start(rows: [Int]) {
        guard !isRunning, let volume = selectedVolume else { return }
        for row in rows {
            results[CellKey(row: row, write: false)] = nil
            results[CellKey(row: row, write: true)] = nil
            updateCell(CellKey(row: row, write: false))
            updateCell(CellKey(row: row, write: true))
        }
        let token = CancelToken()
        let bench = DiskBenchmark(
            config: BenchConfig(directory: volume.testDirectory, fileSize: sizeMiB << 20,
                                duration: duration, runs: runs),
            cancel: token
        )
        self.token = token
        current = bench
        setRunning(true)
        setStatus("Preparing...")
        let specs = self.specs
        let interval = self.interval

        Thread.detachNewThread {
            let failure = runBenchmark(bench, specs: specs, rows: rows, interval: interval) { event in
                onMainLoop { self.apply(event) }
            }
            onMainLoop { self.finish(failure) }
        }
    }

    private func apply(_ event: BenchEvent) {
        switch event {
        case let .status(text):
            setStatus(text)
        case let .active(key):
            let previous = active
            active = key
            if let previous { updateCell(previous) }
            if let key { updateCell(key) }
        case let .result(key, result):
            results[key] = result
            updateCell(key)
        }
    }

    private func finish(_ failure: String?) {
        let previous = active
        active = nil
        if let previous { updateCell(previous) }
        setRunning(false)
        token = nil
        current = nil
        setStatus(nil)
        lastRunDate = Date()
        refreshVolumes()
        if let failure, let window { gdm_show_error(cast(window), failure) }
        if let path = options.screenshot, options.autorun {
            afterDelay(milliseconds: 300) { self.saveScreenshot(path) }
        }
    }

    private func stop() {
        token?.cancel()
        setStatus("Stopping...")
    }

    // MARK: - Informe, copiar y guardar

    private var reportText: String {
        let comment = commentEntry.map { String(cString: gdm_entry_text($0)) } ?? ""
        return makeReport(specs: specs, results: { self.results[CellKey(row: $0, write: $1)] },
                          profile: preset.rawValue, sizeMiB: sizeMiB, runs: runs,
                          target: selectedVolume?.label ?? "", drive: selectedVolume?.drive,
                          duration: duration, interval: interval,
                          date: lastRunDate ?? Date(), comment: comment)
    }

    private var fileStem: String {
        "GlassDiskMark_\(Date().formatted(.iso8601.year().month().day()))"
    }

    private func copyResults() {
        guard let window else { return }
        gdk_clipboard_set_text(gtk_widget_get_clipboard(window), reportText)
    }

    private func saveText() {
        guard let window else { return }
        let text = reportText
        choosePath(save: fileStem + ".txt", parent: window, title: "Save (Text)") { [unowned self] path in
            guard let path else { return }
            do { try text.write(toFile: path, atomically: true, encoding: .utf8) }
            catch { gdm_show_error(cast(window), error.localizedDescription) }
            _ = self
        }
    }

    /// Guarda la ventana (con su barra de título) como PNG, igual que "Save (Image)" en Mac.
    /// Se dibuja la propia ventana: no hace falta permiso para capturar la pantalla.
    private func saveImage() {
        guard let window else { return }
        gtk_window_set_focus(cast(window), nil)   // sin el cursor parpadeando en el comentario
        guard let texture = gdm_render_widget(window) else {
            gdm_show_error(cast(window), "Could not capture the window.")
            return
        }
        choosePath(save: fileStem + ".png", parent: window, title: "Save (Image)") { path in
            if let path, gdk_texture_save_to_png(texture, path) == 0 {
                gdm_show_error(cast(window), "Could not save \(path).")
            }
            g_object_unref(UnsafeMutableRawPointer(texture))
        }
    }

    private func saveScreenshot(_ path: String) {
        guard let window else { return }
        gtk_window_set_focus(cast(window), nil)
        if let texture = gdm_render_widget(window) {
            if gdk_texture_save_to_png(texture, path) == 0 { fputs("No se pudo guardar \(path)\n", stderr) }
            g_object_unref(UnsafeMutableRawPointer(texture))
        } else {
            fputs("No se pudo capturar la ventana\n", stderr)
        }
        g_application_quit(cast(app))
    }
}
