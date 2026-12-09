import Foundation

// ICNS is a big-endian container of typed image chunks. Preserve the generated PNG alpha.
let iconset = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let entries = [
    ("icp4", "icon_16x16.png"), ("ic11", "icon_16x16@2x.png"),
    ("icp5", "icon_32x32.png"), ("ic12", "icon_32x32@2x.png"),
    ("ic07", "icon_128x128.png"), ("ic13", "icon_128x128@2x.png"),
    ("ic08", "icon_256x256.png"), ("ic14", "icon_256x256@2x.png"),
    ("ic09", "icon_512x512.png"), ("ic10", "icon_512x512@2x.png")
]
func length(_ count: Int) -> Data {
    var value = UInt32(count).bigEndian
    return withUnsafeBytes(of: &value) { Data($0) }
}
var chunks = Data()
for (type, name) in entries {
    let png = try Data(contentsOf: iconset.appendingPathComponent(name))
    chunks.append(Data(type.utf8))
    chunks.append(length(png.count + 8))
    chunks.append(png)
}
var result = Data("icns".utf8)
result.append(length(chunks.count + 8))
result.append(chunks)
try result.write(to: output, options: .atomic)
