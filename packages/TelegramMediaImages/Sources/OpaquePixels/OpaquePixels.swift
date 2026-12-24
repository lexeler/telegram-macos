public enum OpaquePixels {
    public static func isOpaque(_ pixels: [UInt8], width: Int, bytesPerRow: Int) -> Bool {
        let used = min(bytesPerRow, width * 4)
        guard used > 0, bytesPerRow > 0 else { return true }
        var rowStart = 0
        while rowStart < pixels.count {
            let end = min(rowStart + used, pixels.count)
            var index = rowStart + 3 - rowStart % 4
            var alpha: UInt8 = 255
            while index + 16 <= end {
                let part = pixels[index ..< index + 13]
                alpha &= part[index] & part[index + 4] & part[index + 8] & part[index + 12]
                index += 16
                if alpha != 255 { return false }
            }
            while index < end {
                alpha &= pixels[index]
                index += 4
            }
            if alpha != 255 { return false }
            rowStart += bytesPerRow
        }
        return true
    }
}
