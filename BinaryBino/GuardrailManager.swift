// GuardrailManager.swift
// Permission matrix (Read / Modify / Write) plus an append-only audit log.
// Frameworks: Foundation (Date, UUID, UserDefaults) and Observation (@Observable).
// No Face ID, passcode or biometric checks: these are plain in-app switches by design.

import Foundation   // Date (timestamps), UUID (row identity), UserDefaults (remembers toggles)
import Observation  // @Observable macro: SwiftUI views redraw automatically when a stored property changes

/// The three permission families the user can switch on or off.
/// `Sendable` lets these values cross concurrency boundaries safely (Swift 6 requirement, harmless in Swift 5).
enum PermissionKind: String, CaseIterable, Sendable {
    /// READ: bringing bytes INTO the app (file importer, Share Sheet, clipboard hex).
    case read
    /// MODIFY: changing or annotating the in-memory binary (byte patches, notes, saving edits).
    case modify
    /// WRITE: sending bytes OUT of the app sandbox (fileExporter for patched binaries and reports).
    case write
}

/// Every operation that must pass through the guardrail before it runs.
/// Using an enum (instead of free-form strings) means the compiler checks that every case is handled.
enum GuardedAction: String, CaseIterable, Sendable {
    /// User picked a file with .fileImporter.
    case importBinary
    /// A file was handed to us from another app via "Open in…" / Share Sheet.
    case shareSheetImport
    /// Hex text was pasted from the clipboard.
    case pasteHex
    /// User staged a single-byte change (not yet applied to the overlay).
    case stagePatch
    /// User added an analyst note or bookmark at an offset.
    case addNote
    /// Staged changes were committed into the patch overlay.
    case saveEdits
    /// Patched binary is being exported out of the sandbox.
    case exportBinary
    /// Triage report is being exported out of the sandbox.
    case exportReport

    /// Which permission switch controls this action. The `switch` must list every case,
    /// so adding a new GuardedAction later forces us to decide its permission family.
    var permission: PermissionKind {
        /// Pattern-match on self; each group of cases returns the matching family.
        switch self {
        /// Everything that brings data in is governed by READ.
        case .importBinary, .shareSheetImport, .pasteHex:
            return .read
        /// Everything that changes the in-memory binary is governed by MODIFY.
        case .stagePatch, .addNote, .saveEdits:
            return .modify
        /// Everything that sends data out of the sandbox is governed by WRITE.
        case .exportBinary, .exportReport:
            return .write
        }
    }
}

/// One immutable row of the audit log. `let` properties cannot be changed after creation.
struct AuditEntry: Identifiable, Sendable {
    /// Unique identity so SwiftUI's List can track each row.
    let id = UUID()
    /// When the decision was made (wall-clock time, used for display and forensics).
    let timestamp: Date
    /// Which operation was attempted.
    let action: GuardedAction
    /// Which permission family governed it (stored so the log stays readable even if the mapping changes later).
    let permission: PermissionKind
    /// true = the operation ran (ALLOWED); false = the operation was refused (BLOCKED).
    let allowed: Bool
}

/// Holds the three permission switches and the audit log. One instance lives for the whole app session.
/// `@Observable` makes every stored property observable, so SwiftUI views update when a switch flips.
@Observable
final class GuardrailManager {
    /// UserDefaults keys, grouped in a private namespace so they cannot clash with other stored values.
    private enum Keys {
        /// Key for the READ switch.
        static let read = "guard.canReadFiles"
        /// Key for the MODIFY switch.
        static let modify = "guard.canModifyEntries"
        /// Key for the WRITE switch.
        static let write = "guard.canWriteExports"
    }

    /// READ switch. Gates imports, Share Sheet ingestion and clipboard hex pasting.
    /// The `didSet` observer runs after every change and saves the new value immediately (persistent across launches).
    var canReadFiles: Bool = true {
        didSet { defaults.set(canReadFiles, forKey: Keys.read) }
    }

    /// MODIFY switch. When OFF the app behaves as a "Read-Only Forensic Mode": no patches, no notes, no saves.
    var canModifyEntries: Bool = true {
        didSet { defaults.set(canModifyEntries, forKey: Keys.modify) }
    }

    /// WRITE switch. Gates every export that leaves the app sandbox.
    var canWriteExports: Bool = true {
        didSet { defaults.set(canWriteExports, forKey: Keys.write) }
    }

    /// The store the switches are saved to. The app passes `.standard`; unit tests pass a private suite so they
    /// never change the switches the app itself uses. Private, so only this class reads or writes it.
    private let defaults: UserDefaults

    /// The audit log. `private(set)` means views can READ it but only this class can APPEND to it.
    /// There is deliberately no remove/clear method: the log is immutable from the outside.
    private(set) var auditLog: [AuditEntry] = []

    /// Initializer: loads saved switch positions. Assignments inside init do NOT trigger didSet,
    /// so loading never writes the values back to UserDefaults again.
    /// - Parameter defaults: where the switches are stored. Defaults to the app's own store.
    init(defaults: UserDefaults = .standard) {
        /// Keep the store so the didSet observers above can save into it.
        self.defaults = defaults
        /// `object(forKey:)` returns nil if never saved; `as? Bool` safely downcasts; `?? true` means "allowed by default".
        canReadFiles = defaults.object(forKey: Keys.read) as? Bool ?? true
        /// Same pattern for the MODIFY switch.
        canModifyEntries = defaults.object(forKey: Keys.modify) as? Bool ?? true
        /// Same pattern for the WRITE switch.
        canWriteExports = defaults.object(forKey: Keys.write) as? Bool ?? true
    }

    /// Returns the current state of the switch that governs a permission family.
    /// - Parameter kind: which family to check.
    /// - Returns: true if that family is currently allowed.
    func isEnabled(_ kind: PermissionKind) -> Bool {
        /// Map each family to its own stored switch.
        switch kind {
        /// READ maps to canReadFiles.
        case .read: return canReadFiles
        /// MODIFY maps to canModifyEntries.
        case .modify: return canModifyEntries
        /// WRITE maps to canWriteExports.
        case .write: return canWriteExports
        }
    }

    /// The single choke-point. EVERY guarded operation in the app calls this first and must obey its answer.
    /// It always appends an audit entry, whether the action was allowed or blocked.
    /// - Parameter action: the operation the app is about to perform.
    /// - Returns: true if the caller may proceed, false if it must abort.
    func request(_ action: GuardedAction) -> Bool {
        /// Look up the switch that governs this action's family.
        let allowed = isEnabled(action.permission)
        /// Record the decision with a timestamp. Appending is the only way the log changes.
        auditLog.append(
            AuditEntry(
                timestamp: Date(),              // current wall-clock time
                action: action,                 // what was attempted
                permission: action.permission,  // which switch decided it
                allowed: allowed                // the outcome
            )
        )
        /// Hand the decision back to the caller.
        return allowed
    }
}
