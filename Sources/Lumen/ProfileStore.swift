import AppKit
import ImageIO

final class ProfileStore {
    let directory: URL
    private let imageDirectory: URL
    private var cache: [String: NSImage] = [:]

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lumen", isDirectory: true)
        imageDirectory = self.directory.appendingPathComponent("Images", isDirectory: true)
    }

    func load() throws -> AppConfiguration {
        let url = directory.appendingPathComponent("configuration.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return AppConfiguration() }
        let config = try JSONDecoder().decode(AppConfiguration.self, from: Data(contentsOf: url))
        guard config.version == 1, (1...240).contains(config.delayMinutes),
              config.profiles.values.allSatisfy({ profile in
                  profile.regions.count <= 100 && profile.regions.allSatisfy(\.isValid)
                      && profile.backgroundHex.count == 6 && UInt32(profile.backgroundHex, radix: 16) != nil
                      && (profile.imageName == nil || safeImageName(profile.imageName!))
              }) else { throw StoreError.invalidConfiguration }
        return config
    }

    func save(_ configuration: AppConfiguration) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(configuration).write(to: directory.appendingPathComponent("configuration.json"), options: .atomic)
    }

    func importImage(_ source: URL) throws -> String {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { throw StoreError.invalidImage }
        try FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".png"
        let representation = NSBitmapImageRep(cgImage: thumbnail)
        guard let data = representation.representation(using: .png, properties: [:]) else { throw StoreError.invalidImage }
        try data.write(to: imageDirectory.appendingPathComponent(name), options: .atomic)
        cache[name] = NSImage(cgImage: thumbnail, size: .zero)
        return name
    }

    func image(named name: String?) -> NSImage? {
        guard let name, safeImageName(name) else { return nil }
        if let image = cache[name] { return image }
        guard let image = NSImage(contentsOf: imageDirectory.appendingPathComponent(name)) else { return nil }
        cache[name] = image
        return image
    }

    private func safeImageName(_ name: String) -> Bool {
        !name.isEmpty && name == URL(fileURLWithPath: name).lastPathComponent && !name.contains("..")
    }

    enum StoreError: LocalizedError {
        case invalidConfiguration, invalidImage
        var errorDescription: String? {
            switch self {
            case .invalidConfiguration: return "配置格式无效，已使用全遮挡默认设置。原配置文件保留在本地。"
            case .invalidImage: return "无法读取这张图片，请选择 PNG 或 JPEG 静态图片。"
            }
        }
    }
}
