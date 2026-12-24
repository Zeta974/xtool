extension String {
    /// Whether Foundation stores the string in the pointer itself, so that equal strings are the same object:
    /// strings of up to 7 ASCII characters, up to 9 of its 64 most common characters, or up to 11 of the most
    /// common 32.
    var isTaggedPointer: Bool {
        let common = "eilotrm.apdnsIc ufkMShjTRxgC4013bDNvwyUL2O856P-B79AFKEWV_zGJ/HYX"
        guard utf8.allSatisfy({ $0 < 128 }) else { return false }
        switch utf8.count {
        case 1...7: return true
        case 8...9: return allSatisfy { common.contains($0) }
        case 10...11: return allSatisfy { common.prefix(32).contains($0) }
        default: return false
        }
    }
}
