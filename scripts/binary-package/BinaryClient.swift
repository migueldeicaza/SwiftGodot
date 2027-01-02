import SwiftGodot

@Godot
final class BinaryClientNode: Node {
    func startTask() {
        GodotTasks(owner: self).run("wait") { frames in
            try await frames.wait(frames: 1)
        }
    }
}

print(Vector2.zero)
