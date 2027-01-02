//
//  NotificationRegistrationTests.swift
//  SwiftGodotTestExtension
//

import SwiftGodot

/// A notification no Godot class sends, so only the tests' own calls are counted.
private let probeNotification: Int32 = 90_001

@Godot
class NotificationCountingNode: Node {
    var probeCount = 0

    override func _notification(code: Int, reversed: Bool) {
        if code == Int(probeNotification) {
            probeCount += 1
        }
    }
}

/// Inherits `_notification` without overriding it.
@Godot
final class InheritedNotificationNode: NotificationCountingNode {}

/// Doesn't override `_notification`, so Godot isn't given a notification callback for it.
@Godot
final class SilentNotificationNode: Node {}

@SwiftGodotTestSuite
final class NotificationRegistrationTests {
    public static var registeredTypes: [Object.Type] {
        [
            NotificationCountingNode.self,
            InheritedNotificationNode.self,
            SilentNotificationNode.self,
        ]
    }

    public func testOverridesNotificationFollowsTheClassHierarchy() {
        assertTrue(NotificationCountingNode._overridesNotification, "A class overriding _notification must say so")
        assertTrue(InheritedNotificationNode._overridesNotification, "A subclass must inherit its superclass's override")
        assertFalse(SilentNotificationNode._overridesNotification, "A class without _notification must not ask for notifications")
        assertFalse(Node._overridesNotification, "Framework classes must not ask for notifications")
    }

    public func testOverrideReceivesNotifications() {
        let node = NotificationCountingNode()
        defer { node.queueFree() }
        node.notification(what: probeNotification)
        node.notification(what: probeNotification, reversed: true)
        assertEqual(node.probeCount, 2, "_notification must receive every notification sent to the object")
    }

    public func testInheritedOverrideReceivesNotifications() {
        let node = InheritedNotificationNode()
        defer { node.queueFree() }
        node.notification(what: probeNotification)
        assertEqual(node.probeCount, 1, "An inherited _notification must still receive notifications")
    }

    public func testClassWithoutOverrideStillWorks() {
        let node = SilentNotificationNode()
        defer { node.queueFree() }
        node.notification(what: probeNotification)
        node.name = "Silent"
        assertEqual(node.name, "Silent", "Objects of classes without a notification callback must work normally")
    }
}
