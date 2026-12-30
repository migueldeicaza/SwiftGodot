//
//  GodotVersion.swift
//  SwiftGodotRuntime
//

import GDExtension

/// The version of the running Godot engine detected at GDExtension startup.
///
/// Equality, hashing, and ordering compare `(major, minor, patch)` so that
/// constants such as ``v4_7`` compare equal to any 4.7.0 engine build regardless
/// of its ``status``, ``build``, or ``fullName`` metadata.
public struct GodotVersion: Equatable, Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: UInt32
    public let minor: UInt32
    public let patch: UInt32
    public let status: String
    public let build: String
    public let fullName: String

    public init(
        major: UInt32,
        minor: UInt32,
        patch: UInt32,
        status: String = "",
        build: String = "",
        fullName: String = ""
    ) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.status = status
        self.build = build
        self.fullName = fullName
    }

    init(_ raw: GDExtensionGodotVersion2) {
        self.init(
            major: raw.major,
            minor: raw.minor,
            patch: raw.patch,
            status: raw.status.map { String(cString: $0) } ?? "",
            build: raw.build.map { String(cString: $0) } ?? "",
            fullName: raw.string.map { String(cString: $0) } ?? ""
        )
    }

    init(_ raw: GDExtensionGodotVersion) {
        self.init(
            major: raw.major,
            minor: raw.minor,
            patch: raw.patch,
            fullName: raw.string.map { String(cString: $0) } ?? ""
        )
    }

    public static let v4_4 = GodotVersion(major: 4, minor: 4, patch: 0)
    public static let v4_5 = GodotVersion(major: 4, minor: 5, patch: 0)
    public static let v4_6 = GodotVersion(major: 4, minor: 6, patch: 0)
    public static let v4_7 = GodotVersion(major: 4, minor: 7, patch: 0)

    public static func == (lhs: GodotVersion, rhs: GodotVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) == (rhs.major, rhs.minor, rhs.patch)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(major)
        hasher.combine(minor)
        hasher.combine(patch)
    }

    public static func < (lhs: GodotVersion, rhs: GodotVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    public var description: String {
        fullName.isEmpty ? "\(major).\(minor).\(patch)" : fullName
    }
}

/// The version of the running Godot engine.
public var godotVersion: GodotVersion {
    gi.godotVersion
}
