import CoreGraphics

/// Where something draggable goes. Its place is kept as a share of the free room, from 0 to 1 each way,
/// so what was put in a corner stays there when the window or the thing itself changes size.
public enum Placement {
    public static func origin(share: CGPoint, size: CGSize, room: CGRect) -> CGPoint {
        CGPoint(x: room.minX + share.x * max(0, room.width - size.width), y: room.minY + share.y * max(0, room.height - size.height))
    }

    /// The share for something put at `origin`, kept inside the room.
    public static func share(origin: CGPoint, size: CGSize, room: CGRect) -> CGPoint {
        func share(_ offset: CGFloat, of free: CGFloat) -> CGFloat { free > 0 ? min(max(offset / free, 0), 1) : 0 }
        return CGPoint(x: share(origin.x - room.minX, of: room.width - size.width), y: share(origin.y - room.minY, of: room.height - size.height))
    }
}
