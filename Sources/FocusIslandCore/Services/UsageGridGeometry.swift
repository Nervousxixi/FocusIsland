import CoreGraphics

/// Pure layout and drag-to-reorder math for the AI usage card grid.
public enum UsageGridGeometry {
    /// Returns true when `index` is the trailing odd card in a multi-column grid and should span full width.
    public static func isFullWidth(index: Int, count: Int, columns: Int = 2) -> Bool {
        columns > 1 && count > 0 && count % columns == 1 && index == count - 1
    }

    /// Computes exact slot frames for `count` cards in a container of `containerWidth`.
    public static func slotFrames(
        count: Int,
        containerWidth: CGFloat,
        rowHeights: [CGFloat],
        columns: Int = 2,
        spacing: CGFloat = 8
    ) -> [CGRect] {
        guard count > 0 else { return [] }
        let safeCols = max(1, columns)
        let width = max(0, containerWidth)
        let halfWidth = safeCols > 1
            ? max(0, (width - spacing * CGFloat(safeCols - 1)) / CGFloat(safeCols))
            : width

        var frames: [CGRect] = []
        frames.reserveCapacity(count)

        var y: CGFloat = 0
        var index = 0
        var rowIndex = 0
        while index < count {
            let rowHeight = rowIndex < rowHeights.count ? max(0, rowHeights[rowIndex]) : 0
            if isFullWidth(index: index, count: count, columns: safeCols) {
                frames.append(CGRect(x: 0, y: y, width: width, height: rowHeight))
                index += 1
            } else {
                for col in 0..<safeCols where index < count {
                    let x = CGFloat(col) * (halfWidth + spacing)
                    frames.append(CGRect(x: x, y: y, width: halfWidth, height: rowHeight))
                    index += 1
                }
            }
            y += rowHeight + spacing
            rowIndex += 1
        }
        return frames
    }

    /// Normalized pointer anchor inside `frame` (`0...1`), so width changes keep the card pinned under the cursor.
    public static func grabFraction(startLocation: CGPoint, in frame: CGRect) -> CGPoint {
        let fx: CGFloat = frame.width > 0
            ? min(max((startLocation.x - frame.minX) / frame.width, 0), 1)
            : 0.5
        let fy: CGFloat = frame.height > 0
            ? min(max((startLocation.y - frame.minY) / frame.height, 0), 1)
            : 0.5
        return CGPoint(x: fx, y: fy)
    }

    /// Translation offset that keeps `grabFraction` of `frame` aligned with `location`.
    public static func dragOffset(location: CGPoint, grabFraction: CGPoint, frame: CGRect) -> CGSize {
        CGSize(
            width: location.x - grabFraction.x * frame.width - frame.minX,
            height: location.y - grabFraction.y * frame.height - frame.minY
        )
    }

    /// Deterministic target insertion index for `point`, guarding against oscillation inside the dragged card's own slot.
    public static func targetIndex(
        for point: CGPoint,
        dragging: AIPlatform,
        orderedPlatforms: [AIPlatform],
        frames: [AIPlatform: CGRect]
    ) -> Int? {
        if frames[dragging]?.contains(point) == true {
            return nil
        }
        for (index, platform) in orderedPlatforms.enumerated() where platform != dragging {
            if frames[platform]?.contains(point) == true {
                return index
            }
        }
        return nil
    }
}
