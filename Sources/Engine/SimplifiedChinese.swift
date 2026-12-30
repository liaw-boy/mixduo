import Foundation

public enum SimplifiedChinese {
    /// Traditional to simplified, by the system's own transform; everything that is not Chinese comes back unchanged.
    /// shortcut: the transform goes mostly character by character (乾隆 becomes 干隆, 著 stays), use a phrase table if users ask.
    public static func convert(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
    }
}
