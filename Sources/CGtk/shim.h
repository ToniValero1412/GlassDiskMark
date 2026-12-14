// Puente entre Swift y GTK 4: lo que Swift no puede llamar directamente (macros, funciones
// variádicas, y API que cambia entre versiones de GTK) se envuelve aquí en funciones simples.
#ifndef GLASSDISKMARK_GTK_SHIM_H
#define GLASSDISKMARK_GTK_SHIM_H

#include <gtk/gtk.h>
#include <pango/pangocairo.h>

typedef void (*gdm_path_callback)(const char *path, void *data);

// MARK: - Tipos y conversiones

static inline GType gdm_type_boolean(void) { return G_TYPE_BOOLEAN; }
static inline GType gdm_type_string(void) { return G_TYPE_STRING; }
static inline const GVariantType *gdm_variant_type_string(void) { return G_VARIANT_TYPE_STRING; }

/// La ventana siempre en claro, como la original: los colores están fijados.
static inline void gdm_force_light_theme(void) {
    GtkSettings *settings = gtk_settings_get_default();
    if (settings == NULL) return;
    g_object_set(settings, "gtk-application-prefer-dark-theme", FALSE, NULL);
    gchar *theme = NULL;
    g_object_get(settings, "gtk-theme-name", &theme, NULL);
    if (theme != NULL && g_str_has_suffix(theme, "-dark")) {
        gchar *light = g_strndup(theme, strlen(theme) - 5);
        g_object_set(settings, "gtk-theme-name", light, NULL);
        g_free(light);
    }
    g_free(theme);
}

/// Hoja de estilos de la aplicación. Va por encima incluso del gtk.css del usuario (prioridad USER),
/// porque la ventana tiene colores fijos, como la de Mac; los menús siguen el tema del sistema.
static inline void gdm_install_css(const char *css) {
    GtkCssProvider *provider = gtk_css_provider_new();
#if GTK_CHECK_VERSION(4, 12, 0)
    gtk_css_provider_load_from_string(provider, css);
#else
    gtk_css_provider_load_from_data(provider, css, -1);
#endif
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(provider),
                                               GTK_STYLE_PROVIDER_PRIORITY_USER + 1);
    g_object_unref(provider);
}

/// Texto de un GtkEntry (GtkEditable es una interfaz: Swift no puede hacer la conversión solo).
static inline const char *gdm_entry_text(GtkWidget *entry) {
    return gtk_editable_get_text(GTK_EDITABLE(entry));
}

/// Fuente de las casillas: la del sistema, en negrita, con cifras de ancho fijo.
static inline void gdm_layout_set_font(PangoLayout *layout, double pixels) {
    PangoFontDescription *font = pango_font_description_from_string("Sans Bold");
    pango_font_description_set_absolute_size(font, pixels * PANGO_SCALE);
    pango_layout_set_font_description(layout, font);
    pango_font_description_free(font);
    PangoAttrList *attrs = pango_attr_list_new();
    pango_attr_list_insert(attrs, pango_attr_font_features_new("tnum"));
    pango_layout_set_attributes(layout, attrs);
    pango_attr_list_unref(attrs);
}

static inline int gdm_text_width(GtkWidget *label, const char *text) {
    PangoLayout *layout = gtk_widget_create_pango_layout(label, text);
    int width = 0;
    pango_layout_get_pixel_size(layout, &width, NULL);
    g_object_unref(layout);
    return width;
}

/// Pone "nombre cifras" en el desplegable. Si no cabe en `available` píxeles, primero reduce el
/// texto (hasta el 70 %, como minimumScaleFactor en Mac) y después recorta solo el nombre con "…":
/// las cifras ("81% (380/467GiB)") se ven siempre enteras.
static inline void gdm_label_set_fitted_text(GtkWidget *label, const char *name, const char *suffix, int available) {
    gchar *text = suffix && *suffix ? g_strconcat(name, " ", suffix, NULL) : g_strdup(name);
    double scale = 1.0;
    int width = gdm_text_width(label, text);
    if (width > available && width > 0) {
        scale = (double)available / width;
        if (scale < 0.7) scale = 0.7;
        glong length = g_utf8_strlen(name, -1);
        while (width * scale > available && length > 1) {
            length--;
            gchar *cut = g_utf8_substring(name, 0, length);
            g_free(text);
            text = suffix && *suffix ? g_strconcat(cut, "… ", suffix, NULL) : g_strconcat(cut, "…", NULL);
            g_free(cut);
            width = gdm_text_width(label, text);
        }
    }
    gtk_label_set_text(GTK_LABEL(label), text);
    PangoAttrList *attrs = pango_attr_list_new();
    if (scale < 1.0) pango_attr_list_insert(attrs, pango_attr_scale_new(scale));
    gtk_label_set_attributes(GTK_LABEL(label), attrs);
    pango_attr_list_unref(attrs);
    g_free(text);
}

// MARK: - Diálogos de archivo (GtkFileDialog desde GTK 4.10; antes, GtkFileChooserNative)

typedef struct {
    gdm_path_callback callback;
    void *data;
} GdmPathRequest;

static inline void gdm_path_request_finish(GdmPathRequest *request, GFile *file) {
    char *path = file ? g_file_get_path(file) : NULL;
    request->callback(path, request->data);
    g_free(path);
    if (file) g_object_unref(file);
    g_free(request);
}

#if GTK_CHECK_VERSION(4, 10, 0)

static inline void gdm_folder_done(GObject *source, GAsyncResult *result, gpointer user_data) {
    GFile *file = gtk_file_dialog_select_folder_finish(GTK_FILE_DIALOG(source), result, NULL);
    gdm_path_request_finish(user_data, file);
}

static inline void gdm_save_done(GObject *source, GAsyncResult *result, gpointer user_data) {
    GFile *file = gtk_file_dialog_save_finish(GTK_FILE_DIALOG(source), result, NULL);
    gdm_path_request_finish(user_data, file);
}

static inline void gdm_choose_folder(GtkWindow *parent, const char *title, gdm_path_callback callback, void *data) {
    GdmPathRequest *request = g_new0(GdmPathRequest, 1);
    request->callback = callback;
    request->data = data;
    GtkFileDialog *dialog = gtk_file_dialog_new();
    gtk_file_dialog_set_title(dialog, title);
    gtk_file_dialog_set_accept_label(dialog, "Select");
    gtk_file_dialog_select_folder(dialog, parent, NULL, gdm_folder_done, request);
    g_object_unref(dialog);
}

static inline void gdm_choose_save_path(GtkWindow *parent, const char *title, const char *name,
                                        gdm_path_callback callback, void *data) {
    GdmPathRequest *request = g_new0(GdmPathRequest, 1);
    request->callback = callback;
    request->data = data;
    GtkFileDialog *dialog = gtk_file_dialog_new();
    gtk_file_dialog_set_title(dialog, title);
    gtk_file_dialog_set_initial_name(dialog, name);
    gtk_file_dialog_save(dialog, parent, NULL, gdm_save_done, request);
    g_object_unref(dialog);
}

#else

static inline void gdm_native_done(GtkNativeDialog *dialog, int response, gpointer user_data) {
    GFile *file = response == GTK_RESPONSE_ACCEPT ? gtk_file_chooser_get_file(GTK_FILE_CHOOSER(dialog)) : NULL;
    gdm_path_request_finish(user_data, file);
    g_object_unref(dialog);
}

static inline void gdm_run_native(GtkFileChooserNative *native, gdm_path_callback callback, void *data) {
    GdmPathRequest *request = g_new0(GdmPathRequest, 1);
    request->callback = callback;
    request->data = data;
    g_signal_connect(native, "response", G_CALLBACK(gdm_native_done), request);
    gtk_native_dialog_show(GTK_NATIVE_DIALOG(native));
}

static inline void gdm_choose_folder(GtkWindow *parent, const char *title, gdm_path_callback callback, void *data) {
    GtkFileChooserNative *native = gtk_file_chooser_native_new(
        title, parent, GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER, "Select", "Cancel");
    gdm_run_native(native, callback, data);
}

static inline void gdm_choose_save_path(GtkWindow *parent, const char *title, const char *name,
                                        gdm_path_callback callback, void *data) {
    GtkFileChooserNative *native = gtk_file_chooser_native_new(
        title, parent, GTK_FILE_CHOOSER_ACTION_SAVE, "Save", "Cancel");
    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(native), name);
    gdm_run_native(native, callback, data);
}

#endif

// MARK: - Avisos

static inline void gdm_show_error(GtkWindow *parent, const char *message) {
#if GTK_CHECK_VERSION(4, 10, 0)
    GtkAlertDialog *alert = gtk_alert_dialog_new("Error");
    gtk_alert_dialog_set_detail(alert, message);
    gtk_alert_dialog_show(alert, parent);
    g_object_unref(alert);
#else
    GtkWidget *dialog = gtk_message_dialog_new(parent, GTK_DIALOG_MODAL | GTK_DIALOG_DESTROY_WITH_PARENT,
                                               GTK_MESSAGE_ERROR, GTK_BUTTONS_OK, "Error");
    gtk_message_dialog_format_secondary_text(GTK_MESSAGE_DIALOG(dialog), "%s", message);
    g_signal_connect(dialog, "response", G_CALLBACK(gtk_window_destroy), NULL);
    gtk_window_present(GTK_WINDOW(dialog));
#endif
}

static inline void gdm_show_about(GtkWindow *parent, const char *name, const char *version,
                                  const char *comments, const char *website, const char *icon) {
    GtkWidget *about = gtk_about_dialog_new();
    GtkAboutDialog *dialog = GTK_ABOUT_DIALOG(about);
    gtk_about_dialog_set_program_name(dialog, name);
    gtk_about_dialog_set_version(dialog, version);
    gtk_about_dialog_set_comments(dialog, comments);
    gtk_about_dialog_set_website(dialog, website);
    gtk_about_dialog_set_license_type(dialog, GTK_LICENSE_MIT_X11);
    gtk_about_dialog_set_logo_icon_name(dialog, icon);
    gtk_window_set_transient_for(GTK_WINDOW(about), parent);
    gtk_window_set_modal(GTK_WINDOW(about), TRUE);
    gtk_window_present(GTK_WINDOW(about));
}

// MARK: - Captura de la ventana

/// Dibuja el widget (con su barra de título si la tiene) en una textura; NULL si no se puede.
static inline GdkTexture *gdm_render_widget(GtkWidget *widget) {
    int width = gtk_widget_get_width(widget);
    int height = gtk_widget_get_height(widget);
    GtkNative *native = gtk_widget_get_native(widget);
    if (width <= 0 || height <= 0 || native == NULL) return NULL;
    GskRenderer *renderer = gtk_native_get_renderer(native);
    if (renderer == NULL) return NULL;

    GdkPaintable *paintable = gtk_widget_paintable_new(widget);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, GDK_SNAPSHOT(snapshot), width, height);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    g_object_unref(paintable);
    if (node == NULL) return NULL;

    graphene_rect_t bounds = GRAPHENE_RECT_INIT(0, 0, width, height);
    GdkTexture *texture = gsk_renderer_render_texture(renderer, node, &bounds);
    gsk_render_node_unref(node);
    return texture;
}

#endif
