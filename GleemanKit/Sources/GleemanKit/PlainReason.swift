import Foundation

/// Why a file or folder could not be read or saved, in words for the listener and with what to do next. The system's own words go
/// to the log, never to them.
public func plainReason(_ error: any Error) -> String {
    var found: [NSError] = [error as NSError]
    // The cause is often wrapped in another error, never deeply.
    while found.count < 6, let under = found.last?.userInfo[NSUnderlyingErrorKey] as? NSError { found.append(under) }
    func any(_ domain: String, _ codes: Set<Int>) -> Bool { found.contains { $0.domain == domain && codes.contains($0.code) } }
    func cocoa(_ codes: CocoaError.Code...) -> Bool { any(NSCocoaErrorDomain, Set(codes.map(\.rawValue))) }
    if cocoa(.fileWriteOutOfSpace) || any(NSPOSIXErrorDomain, [Int(ENOSPC), Int(EDQUOT)]) {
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
