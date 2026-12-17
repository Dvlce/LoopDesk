import Foundation

enum Strings {
    static var systemLanguage: String {
        Locale.preferredLanguages.first?.hasPrefix("it") == true ? "it" : "en"
    }
    static let values: [String: (String, String)] = [
        "library": ("Libreria", "Library"), "settings": ("Impostazioni", "Settings"),
        "guide": ("Guida", "Help"),
        "add": ("Aggiungi sfondo", "Add wallpaper"),
        "addMenu": ("Aggiungi GIF o video…", "Add GIF or video…"),
        "openLibrary": ("Apri libreria", "Open library"), "folder": ("Cartella sfondi", "Wallpaper folder"),
        "openFolder": ("Apri cartella", "Open folder"), "github": ("GitHub", "GitHub"),
        "pause": ("Pausa", "Pause"), "resume": ("Riprendi", "Resume"), "paused": ("In pausa", "Paused"),
        "playback": ("Riproduzione", "Playback"), "current": ("Sfondo attuale", "Current wallpaper"),
        "inUse": ("In uso", "Active"), "muted": ("audio spento", "muted"), "loop": ("in loop", "loop"),
        "battery": ("Batteria", "Battery"), "ac": ("Alimentatore", "Power adapter"),
        "emptyTitle": ("Nessuno sfondo", "No wallpapers"),
        "emptyBody": ("Aggiungi una GIF o un video.", "Add a GIF or video."),
        "firstImport": ("Aggiungi file", "Add files"),
        "folderHint": (
            "I file aggiunti vengono importati automaticamente.",
            "Files added here are imported automatically."
        ),
        "preparing": ("Preparazione…", "Preparing…"), "retry": ("Riprova", "Retry"),
        "reveal": ("Mostra nel Finder", "Show in Finder"), "trash": ("Sposta nel Cestino", "Move to Trash"),
        "speed": ("Velocità", "Speed"),
        "speedHint": (
            "Velocità di riproduzione del file selezionato.", "Playback speed of the selected file."
        ),
        "desktop": ("Desktop", "Desktop"), "fit": ("Adatta senza ritagliare", "Fit without cropping"),
        "power": ("Energia", "Power"),
        "batterySaver": ("Usa la versione leggera a batteria", "Use lower-load version on battery"),
        "pauseCovered": ("Pausa quando il desktop è coperto", "Pause when the desktop is covered"),
        "hideIcons": ("Nascondi icone", "Hide desktop icons"),
        "fps": ("Limite FPS", "FPS limit"),
        "preparingFPS": ("Preparazione video con limite FPS…", "Preparing frame-rate variant…"),
        "fpsHint": (
            "Limita i fotogrammi senza cambiare la velocità. I file con meno FPS mantengono la loro frequenza.",
            "Caps frames without changing playback speed. Lower-FPS files keep their original frame rate."
        ),
        "pauseHint": (
            "Pausa automatica a schermo spento, con Risparmio energetico o temperatura elevata.",
            "Pauses when the display is asleep, Low Power Mode is enabled or the Mac gets too hot."
        ),
        "restore": ("Ripristina sfondo precedente", "Restore previous wallpaper"),
        "language": ("Lingua", "Language"), "login": ("Apri all’accesso", "Launch at login"),
        "quit": ("Esci da LoopDesk", "Quit LoopDesk"),
        "help1title": ("Aggiungi file", "Add files"),
        "help1body": (
            "Usa Aggiungi, trascina un file nella finestra o copialo nella cartella degli sfondi.",
            "Use Add, drag a file into this window or copy it to the wallpaper folder."
        ),
        "help2title": ("Scegli uno sfondo", "Select a wallpaper"),
        "help2body": (
            "Fai clic su una miniatura per applicarla al desktop e al blocco.",
            "Click a thumbnail to apply it to the desktop and lock screen."
        ),
        "help3title": ("Regola la riproduzione", "Adjust playback"),
        "help3body": (
            "Velocità, formato e risparmio energetico sono nelle impostazioni.",
            "Speed, display mode and battery options are in Settings."
        ),
        "selectFiles": (
            "Scegli GIF o video. Verranno copiati nella cartella degli sfondi.",
            "Select GIFs or videos. They will be copied to the wallpaper folder."
        ),
        "emptyStatus": ("Aggiungi uno sfondo", "Add a wallpaper"),
        "restored": ("Sfondo precedente ripristinato", "Previous wallpaper restored"),
        "screenOff": ("Pausa · schermo spento", "Paused · display asleep"),
        "powerPause": ("Pausa · risparmio energetico", "Paused · power saving"),
        "covered": ("Pausa · desktop coperto", "Paused · desktop covered"),
        "locked": ("Riproduzione · blocco", "Playing · lock screen"),
        "playing": ("In riproduzione", "Playing"), "connecting": ("Attivazione…", "Activating…"),
        "preview": ("Anteprima", "Preview"), "ready": ("Pronto", "Ready"),
    ]
    static func text(_ key: String, language: String = systemLanguage) -> String {
        guard let pair = values[key] else { return key }
        return language == "it" ? pair.0 : pair.1
    }
    static func error(_ message: String, language: String) -> String {
        if language == "it", message == "Output video already exists." {
            return "Il video di destinazione esiste già."
        }
        guard language == "en" else { return message }
        let errors: [String: String] = [
            "Scegli una GIF o un video MOV/MP4.": "Select a GIF or MOV/MP4 video.",
            "Questo file non contiene un video leggibile. Usa GIF, MOV o MP4.":
                "This file does not contain a readable video. Use GIF, MOV or MP4.",
            "GIF non leggibile.": "Unable to read this GIF.",
            "La GIF non contiene fotogrammi.": "This GIF contains no frames.",
            "Fotogramma GIF danneggiato.": "The GIF contains a damaged frame.",
            "Anteprima non disponibile.": "Preview unavailable.",
            "Conversione HEVC non disponibile.": "HEVC conversion unavailable.",
            "Conversione video interrotta.": "Video conversion interrupted.",
            "Memoria video non disponibile.": "Video memory unavailable.",
            "Nessun fotogramma nella GIF.": "The GIF contains no frames.",
            "Formato dello sfondo macOS non riconosciuto.": "Unsupported macOS wallpaper store format.",
            "Configurazione dello sfondo non leggibile.": "Unable to read the wallpaper configuration.",
            "Impossibile registrare il componente sfondo.": "Unable to register the wallpaper extension.",
            "Il componente sfondo non è installato. Ricompila l’app con Scripts/build.sh.":
                "The wallpaper extension is not installed. Rebuild the app with Scripts/build.sh.",
            "Nessun video nel file.": "This file contains no video.",
            "Preparazione HEVC non riuscita.": "Unable to prepare HEVC encoding.",
            "Buffer video non disponibile.": "Video buffer unavailable.",
            "Impossibile preparare il fotogramma.": "Unable to prepare the frame.",
            "Video incompleto.": "Incomplete video.",
            "Scrittura del video non riuscita.": "Unable to write the video.",
            "Encoder non pronto.": "Video encoder is not ready.",
            "Scrittura video interrotta.": "Video writing interrupted.",
            "Fotogramma non salvato.": "Unable to save the frame.",
            "Salvataggio del video non riuscito.": "Unable to save the video.",
        ]
        for (prefix, translation) in [
            ("Encoder HEVC hardware non disponibile (", "HEVC encoder unavailable ("),
            ("Opzione HEVC non supportata (", "Unsupported HEVC option ("),
            ("Codifica del fotogramma non riuscita (", "Frame encoding failed ("),
            ("Encoder video non riuscito (", "Video encoder failed ("),
        ] where message.hasPrefix(prefix) {
            return translation + message.dropFirst(prefix.count)
        }
        return errors[message] ?? message
    }

}
