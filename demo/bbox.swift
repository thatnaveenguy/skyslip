import AppKit

// Prints "name x y width height" in pixels for the pure-black notch panel in
// each PNG from `Daily --snapshot`, where everything around the panel is the
// stand-in desktop and menu bar. Used by make.sh to crop each state.
for path in CommandLine.arguments.dropFirst() {
    guard let data = FileManager.default.contents(atPath: path), let rep = NSBitmapImageRep(data: data) else {
        FileHandle.standardError.write("bbox: can't read \(path)\n".data(using: .utf8)!)
        exit(1)
    }
    var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y) else { continue }
            if c.redComponent < 0.01 && c.greenComponent < 0.01 && c.blueComponent < 0.01 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
    }
    guard maxX >= 0 else {
        FileHandle.standardError.write("bbox: no black panel in \(path)\n".data(using: .utf8)!)
        exit(1)
    }
    print((path as NSString).lastPathComponent, minX, minY, maxX - minX + 1, maxY - minY + 1)
}
