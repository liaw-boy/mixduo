import Foundation

/// Helpers for the data files that the Studio and the input method, two processes, both read and write.
extension URL {
    var fileModificationDate: Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// For an unreadable file: the next save goes over it.
    func keepDamagedCopy() {
        let copy = appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: self, to: copy)
    }

    /// When the user clears learned data, an old damaged copy must not keep it.
    public func removeDamagedCopy() {
        try? FileManager.default.removeItem(at: appendingPathExtension("damaged"))
    }
}
