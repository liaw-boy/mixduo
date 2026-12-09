import Foundation

/// Proper casing for names that are (almost) never written in lowercase: iphone → iPhone.
/// Only all-lowercase input is changed, so anything typed with Shift stays as typed. Words that are also
/// commands or common words (docker, git, line, apple) are deliberately left out: terminal users type them lowercase.
public enum EnglishCasing {
    static let table: [String: String] = Dictionary(uniqueKeysWithValues: [
        "iPhone", "iPad", "iPadOS", "iOS", "macOS", "watchOS", "visionOS", "tvOS", "iCloud", "iMessage",
        "iMac", "MacBook", "AirPods", "AirDrop", "AirPlay", "FaceTime", "CarPlay", "AppleCare",
        "YouTube", "ChatGPT", "OpenAI", "PowerPoint", "OneDrive", "LinkedIn", "WhatsApp", "TikTok",
        "PlayStation", "JavaScript", "TypeScript", "GitHub", "GitLab", "PayPal", "WordPress", "McDonald's",
        // More from BopoMola's hand-written CC0 list (data/english-extra.txt), commands and common words left out.
        "AirTag", "NotebookLM", "LangChain", "LlamaIndex", "PyTorch", "TensorFlow", "ComfyUI", "DeepMind",
        "DeepSeek", "ElevenLabs", "ByteDance", "MediaTek", "PostgreSQL", "MySQL", "MongoDB", "GraphQL", "SQLite",
        "LaTeX", "WeChat", "PChome", "SaaS", "NVIDIA", "TSMC", "UNIQLO", "MUJI",
    ].map { ($0.lowercased(), $0) })

    public static func apply(_ word: String) -> String {
        guard word == word.lowercased() else { return word }
        return table[word] ?? word
    }
}
