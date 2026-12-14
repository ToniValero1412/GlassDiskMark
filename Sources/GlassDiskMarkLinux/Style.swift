// Medidas y colores de la ventana de Mac (Views.swift → Look), pasados a CSS de GTK.

enum Look {
    static let gap: Int32 = 6
    static let cellGap: Int32 = 7
    static let buttonWidth: Int32 = 107
    static let cellWidth: Int32 = 287
    static let rowHeight: Int32 = 72
    static let comboHeight: Int32 = 37
    static let headerHeight: Int32 = 33

    // Casillas (se dibujan con cairo).
    static let border = (0.62, 0.62, 0.62)
    static let activeBorder = (0.16, 0.40, 0.72)
    static let meterTop = (0.86, 0.94, 1.00)
    static let meterBottom = (0.36, 0.66, 0.97)

    static let css = """
    window.gdm-window, .gdm-content {
        background-color: #f0f0f0;
        color: black;
    }
    window.gdm-window menubar {
        background-color: #f0f0f0;
        background-image: none;
        box-shadow: none;
        border: none;
        color: black;
    }
    window.gdm-window menubar > item {
        color: black;
    }
    window.gdm-window menubar > item:hover,
    window.gdm-window menubar > item:selected {
        background-color: #d8e8f8;
        color: black;
    }

    button.gdm-btn {
        background-color: #73b8fa;
        background-image: linear-gradient(to bottom, #cce8ff 0%, #73b8fa 45%, #3d8fed 100%);
        border: 1px solid #2966b8;
        border-radius: 0;
        box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.45);
        color: black;
        text-shadow: none;
        -gtk-icon-shadow: none;
        padding: 0;
        min-height: 0;
        min-width: 0;
        font-size: 16px;
        font-weight: bold;
        outline: none;
    }
    button.gdm-btn label {
        font-weight: bold;
    }
    button.gdm-btn:hover {
        background-image: linear-gradient(to bottom, #cce8ff 0%, #73b8fa 45%, #3d8fed 100%);
    }
    button.gdm-btn:active, button.gdm-btn:checked {
        background-image: linear-gradient(to bottom, #3d8fed 0%, #73b8fa 100%);
    }
    button.gdm-btn:disabled {
        filter: saturate(0.35);
    }
    button.gdm-btn label, button.gdm-btn:disabled label {
        color: black;
    }
    button.gdm-all {
        font-size: 17px;
    }

    menubutton.gdm-combo > button {
        background-color: white;
        background-image: none;
        border: 1px solid #9e9e9e;
        border-radius: 0;
        box-shadow: none;
        color: black;
        text-shadow: none;
        padding: 0 8px 0 9px;
        min-height: 0;
        font-size: 20px;
        font-weight: normal;
    }
    menubutton.gdm-combo > button:disabled label {
        color: #808080;
    }
    menubutton.gdm-combo image {
        color: #595959;
        -gtk-icon-size: 13px;
    }

    label.gdm-header {
        font-size: 21px;
        font-weight: bold;
        color: black;
    }

    entry.gdm-comment {
        background-color: white;
        background-image: none;
        border: 1px solid #9e9e9e;
        border-radius: 0;
        box-shadow: none;
        outline: none;
        color: black;
        caret-color: black;
        font-size: 20px;
        font-weight: bold;
        padding: 0 9px;
        min-height: 38px;
    }
    entry.gdm-comment:focus-within {
        border-color: #9e9e9e;
        box-shadow: none;
        outline: none;
    }
    """
}
