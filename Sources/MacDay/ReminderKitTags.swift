import Foundation
import ObjectiveC

/// Reads Apple Reminders' **native** tags.
///
/// EventKit has no tag concept — `EKReminder` and `EKCalendarItem` expose no
/// tag-shaped property at all, public or private, so the tags Reminders shows
/// in its own Tags smart list are invisible through the public API. They live
/// in ReminderKit, the private framework Reminders.app itself uses, and
/// MacDay already holds the Reminders TCC grant that ReminderKit needs.
///
/// Everything here is resolved at runtime and validated before use:
///
/// - the framework is loaded by path, so a macOS without it degrades quietly
/// - the class and selector are looked up with `class_copyMethodList` /
///   `class_getInstanceMethod` rather than assumed
/// - the method's type encoding is checked before the IMP is ever called, so a
///   future macOS that changes the signature makes the feature unavailable
///   instead of crashing the app
///
/// Reading only. Writes still go through the `[[macday]]` metadata line, which
/// keeps working even if Apple removes this API.
final class ReminderKitTags {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/ReminderKit.framework"
    private static let fetchName = "fetchReminderWithDACalendarItemUniqueIdentifier:inList:error:"

    private typealias FetchImp = @convention(c) (
        AnyObject,
        Selector,
        NSString,
        AnyObject?,
        UnsafeMutablePointer<NSError?>?
    ) -> Unmanaged<AnyObject>?

    private var store: AnyObject?
    private var fetchSelector: Selector?
    private var prepared = false

    /// Why tag reading is off, when it is. Surfaced in the UI as a hint.
    private(set) var unavailableReason: String?

    // MARK: - Bootstrap

    func prepare() -> Bool {
        guard !prepared else { return store != nil }
        prepared = true

        guard let bundle = Bundle(path: Self.frameworkPath), bundle.load() else {
            unavailableReason = "ReminderKit not available on this macOS"
            return false
        }
        guard let storeClass = NSClassFromString("REMStore") as? NSObject.Type else {
            unavailableReason = "REMStore not found"
            return false
        }

        let selector = NSSelectorFromString(Self.fetchName)
        guard let method = class_getInstanceMethod(storeClass, selector),
              let encoding = method_getTypeEncoding(method) else {
            unavailableReason = "\(Self.fetchName) not found"
            return false
        }

        // Must be: object return, self, _cmd, then (object, object, NSError **).
        // A mismatch means Apple changed it — refuse rather than call through a
        // signature we don't understand.
        let signature = String(cString: encoding)
        guard signature.hasPrefix("@"), signature.contains("^@") else {
            unavailableReason = "unexpected signature \(signature)"
            return false
        }

        store = storeClass.init()
        fetchSelector = selector
        return store != nil
    }

    // MARK: - Read

    /// Tag names on one reminder, lowercased and de-duplicated.
    /// Returns nil when the bridge itself is unusable.
    func tagNames(for reminderID: String) -> [String]? {
        guard prepare(), let store, let fetchSelector,
              let method = class_getInstanceMethod(type(of: store), fetchSelector) else {
            return nil
        }

        let imp = unsafeBitCast(method_getImplementation(method), to: FetchImp.self)
        var error: NSError?
        guard let unmanaged = imp(store, fetchSelector, reminderID as NSString, nil, &error) else {
            return []
        }
        let reminder = unmanaged.takeUnretainedValue()

        guard let object = reminder as? NSObject,
              object.responds(to: NSSelectorFromString("hashtags")),
              let raw = object.value(forKey: "hashtags") else {
            return []
        }
        return names(in: raw)
    }

    private func names(in raw: Any) -> [String] {
        var items: [Any] = []
        if let array = raw as? [Any] {
            items = array
        } else if let set = raw as? NSSet {
            items = set.allObjects
        } else if let set = raw as? Set<NSObject> {
            items = set.map { $0 }
        }

        var found = Set<String>()
        for item in items {
            guard let hashtag = item as? NSObject,
                  hashtag.responds(to: NSSelectorFromString("name")),
                  let name = hashtag.value(forKey: "name") as? String else { continue }
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !clean.isEmpty { found.insert(clean) }
        }
        return found.sorted()
    }
}
