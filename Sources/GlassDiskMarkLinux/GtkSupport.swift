import CGtk
import Foundation

// Utilidades para usar GTK (una API de C) desde Swift: conversiones de punteros, señales con
// cierres de Swift, volver al hilo de la interfaz y construir menús.

typealias Widget = UnsafeMutablePointer<GtkWidget>

/// Convierte entre tipos de GTK (GtkWidget* → GtkWindow*, etc.), como las macros GTK_WINDOW().
@inline(__always) func cast<T, U>(_ pointer: UnsafeMutablePointer<U>) -> UnsafeMutablePointer<T> {
    UnsafeMutablePointer<T>(OpaquePointer(pointer))
}

/// Para los tipos que GTK no publica (GtkLabel, GtkDropDown…), que Swift ve como OpaquePointer.
@inline(__always) func opaque<U>(_ pointer: UnsafeMutablePointer<U>) -> OpaquePointer {
    OpaquePointer(pointer)
}

@inline(__always) func raw<U>(_ pointer: UnsafeMutablePointer<U>) -> UnsafeMutableRawPointer {
    UnsafeMutableRawPointer(pointer)
}

@inline(__always) func raw(_ pointer: OpaquePointer) -> UnsafeMutableRawPointer {
    UnsafeMutableRawPointer(pointer)
}

private final class Box<T> {
    let value: T
    init(_ value: T) { self.value = value }
}

// MARK: - Señales

/// Señal que solo recibe el objeto (clicked, y startup/activate/shutdown de la aplicación).
func connect(_ instance: UnsafeMutableRawPointer, _ signal: String, _ handler: @escaping () -> Void) {
    let data = Unmanaged.passRetained(Box(handler)).toOpaque()
    let callback: @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void = { _, data in
        Unmanaged<Box<() -> Void>>.fromOpaque(data!).takeUnretainedValue().value()
    }
    g_signal_connect_data(instance, signal, unsafeBitCast(callback, to: GCallback.self), data,
                          { data, _ in Unmanaged<Box<() -> Void>>.fromOpaque(data!).release() },
                          GConnectFlags(rawValue: 0))
}

/// Señal con un argumento puntero (change-state de una acción recibe el GVariant).
func connect(_ instance: UnsafeMutableRawPointer, _ signal: String,
             _ handler: @escaping (OpaquePointer?) -> Void) {
    let data = Unmanaged.passRetained(Box(handler)).toOpaque()
    let callback: @convention(c) (UnsafeMutableRawPointer?, OpaquePointer?, UnsafeMutableRawPointer?) -> Void = {
        _, argument, data in
        Unmanaged<Box<(OpaquePointer?) -> Void>>.fromOpaque(data!).takeUnretainedValue().value(argument)
    }
    g_signal_connect_data(instance, signal, unsafeBitCast(callback, to: GCallback.self), data,
                          { data, _ in Unmanaged<Box<(OpaquePointer?) -> Void>>.fromOpaque(data!).release() },
                          GConnectFlags(rawValue: 0))
}

// MARK: - Hilo de la interfaz

/// Ejecuta `work` en el hilo de GTK (el único que puede tocar la ventana).
func onMainLoop(_ work: @escaping () -> Void) {
    let data = Unmanaged.passRetained(Box(work)).toOpaque()
    g_idle_add_full(G_PRIORITY_DEFAULT, { data in
        Unmanaged<Box<() -> Void>>.fromOpaque(data!).takeRetainedValue().value()
        return 0   // G_SOURCE_REMOVE: una sola vez
    }, data, nil)
}

func afterDelay(milliseconds: UInt32, _ work: @escaping () -> Void) {
    let data = Unmanaged.passRetained(Box(work)).toOpaque()
    g_timeout_add_full(G_PRIORITY_DEFAULT, milliseconds, { data in
        Unmanaged<Box<() -> Void>>.fromOpaque(data!).takeRetainedValue().value()
        return 0
    }, data, nil)
}

// MARK: - Dibujo

/// Dibuja un GtkDrawingArea con un cierre de Swift: recibe el contexto de cairo, ancho y alto.
func setDrawFunction(_ area: Widget, _ draw: @escaping (OpaquePointer, Double, Double) -> Void) {
    let data = Unmanaged.passRetained(Box(draw)).toOpaque()
    gtk_drawing_area_set_draw_func(cast(area), { _, cairo, width, height, data in
        guard let cairo else { return }
        Unmanaged<Box<(OpaquePointer, Double, Double) -> Void>>.fromOpaque(data!).takeUnretainedValue()
            .value(cairo, Double(width), Double(height))
    }, data, { data in
        Unmanaged<Box<(OpaquePointer, Double, Double) -> Void>>.fromOpaque(data!).release()
    })
}

// MARK: - Diálogos (shim.h)

/// Pide una ruta (carpeta o archivo para guardar); `done` recibe nil si se cancela.
func choosePath(save name: String?, parent: Widget, title: String, _ done: @escaping (String?) -> Void) {
    let data = Unmanaged.passRetained(Box(done)).toOpaque()
    let callback: gdm_path_callback = { path, data in
        let done = Unmanaged<Box<(String?) -> Void>>.fromOpaque(data!).takeRetainedValue().value
        done(path.map { String(cString: $0) })
    }
    if let name {
        gdm_choose_save_path(cast(parent), title, name, callback, data)
    } else {
        gdm_choose_folder(cast(parent), title, callback, data)
    }
}

// MARK: - Acciones y menús

/// Acción de la aplicación (app.nombre) sin estado.
@discardableResult
func addAction(_ app: UnsafeMutablePointer<GtkApplication>, _ name: String,
               _ handler: @escaping () -> Void) -> OpaquePointer {
    let action: OpaquePointer = g_simple_action_new(name, nil)!
    // "activate" recibe (acción, parámetro, datos): tres argumentos, aunque el parámetro no se use.
    connect(raw(action), "activate") { (_: OpaquePointer?) in handler() }
    g_action_map_add_action(OpaquePointer(app), action)
    return action
}

/// Acción con un valor de texto elegido entre varios (se muestra como opciones de radio en los menús).
@discardableResult
func addChoiceAction(_ app: UnsafeMutablePointer<GtkApplication>, _ name: String, initial: String,
                     _ handler: @escaping (String) -> Void) -> OpaquePointer {
    let action: OpaquePointer = g_simple_action_new_stateful(name, gdm_variant_type_string(), g_variant_new_string(initial))!
    connect(raw(action), "change-state") { (value: OpaquePointer?) in
        guard let value else { return }
        g_simple_action_set_state(action, value)
        handler(String(cString: g_variant_get_string(value, nil)))
    }
    g_action_map_add_action(OpaquePointer(app), action)
    return action
}

/// Cambia el valor marcado de una acción de opciones sin llamar a su manejador.
func setChoice(_ action: OpaquePointer, _ value: String) {
    g_simple_action_set_state(action, g_variant_new_string(value))
}

func setEnabled(_ action: OpaquePointer, _ enabled: Bool) {
    g_simple_action_set_enabled(action, enabled ? 1 : 0)
}

func setAccelerators(_ app: UnsafeMutablePointer<GtkApplication>, _ action: String, _ accels: [String]) {
    let strings = accels.map { strdup($0) }
    defer { strings.forEach { free($0) } }
    var array: [UnsafePointer<CChar>?] = strings.map { UnsafePointer($0) } + [nil]
    array.withUnsafeMutableBufferPointer { gtk_application_set_accels_for_action(app, action, $0.baseAddress) }
}

/// Menú de GLib construido desde Swift.
struct Menu {
    let pointer: OpaquePointer = g_menu_new()!

    func item(_ label: String, _ action: String) {
        g_menu_append(pointer, label, action)
    }

    /// Opción de radio: marcada cuando el estado de `action` vale `value`.
    func choice(_ label: String, _ action: String, _ value: String) {
        let item = g_menu_item_new(label, nil)
        g_menu_item_set_action_and_target_value(item, action, g_variant_new_string(value))
        g_menu_append_item(pointer, item)
        g_object_unref(UnsafeMutableRawPointer(item))
    }

    func section(_ menu: Menu, label: String? = nil) {
        g_menu_append_section(pointer, label, menu.pointer.asMenuModel)
    }

    func submenu(_ label: String, _ menu: Menu) {
        g_menu_append_submenu(pointer, label, menu.pointer.asMenuModel)
    }

    var model: UnsafeMutablePointer<GMenuModel> { pointer.asMenuModel }
}

extension OpaquePointer {
    /// GMenu es un GMenuModel: la misma dirección con otro tipo.
    var asMenuModel: UnsafeMutablePointer<GMenuModel> { UnsafeMutablePointer(self) }
}
