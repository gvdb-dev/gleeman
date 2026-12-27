import Foundation

/// Why a file or folder could not be read or saved, in words for the listener and with what to do next. The system's own words go
/// to the log, never to them.
public func plainReason(_ error: any Error) -> String {
    let found = causes(error)
    func any(_ domain: String, _ codes: Set<Int>) -> Bool { found.contains { $0.domain == domain && codes.contains($0.code) } }
    func cocoa(_ codes: CocoaError.Code...) -> Bool { any(NSCocoaErrorDomain, Set(codes.map(\.rawValue))) }
    if noRoomLeft(error) {
        return "There is not enough room on this iPhone. Free some, then try again."
    }
    if cocoa(.fileReadNoSuchFile, .fileNoSuchFile) || any(NSPOSIXErrorDomain, [Int(ENOENT)]) {
        return "It is no longer where it was. Find it again in Files, then try again."
    }
    if cocoa(.fileReadNoPermission, .fileWriteNoPermission) || any(NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)]) {
        return "Gleeman was not allowed to open it. Copy it to On My iPhone in Files, then try again."
    }
    if found.contains(where: { $0.domain == NSURLErrorDomain }) || cocoa(.ubiquitousFileUnavailable, .ubiquitousFileNotUploadedDueToQuota, .ubiquitousFileUbiquityServerNotAvailable) {
        return "The connection did not hold. Check it, then try again."
    }
    return "It could not be read or saved. Try again. If it fails again, choose Email us in Settings."
}

/// The iPhone, or what the file was going to, is full.
public func noRoomLeft(_ error: any Error) -> Bool {
    causes(error).contains {
        $0.domain == NSCocoaErrorDomain && $0.code == CocoaError.fileWriteOutOfSpace.rawValue || $0.domain == NSPOSIXErrorDomain && [Int(ENOSPC), Int(EDQUOT)].contains($0.code)
    }
}

/// The error and those under it: the cause is often wrapped in another, never deeply.
private func causes(_ error: any Error) -> [NSError] {
    var found: [NSError] = [error as NSError]
    while found.count < 6, let under = found.last?.userInfo[NSUnderlyingErrorKey] as? NSError { found.append(under) }
    return found
}
