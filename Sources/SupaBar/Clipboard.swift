import AppKit
import SupaBarCore

enum Clipboard {
    static func copySecret(_ value: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType(SecretClipboard.concealedType))
    }
}
