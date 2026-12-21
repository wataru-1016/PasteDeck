import AppKit
import ImageIO
import PasteCore

enum ImageNormalizer {
    private static let allowedImageTypes: Set<String> = [
        "public.png", "public.jpeg", "public.heic", "public.heif", "public.tiff",
        "com.compuserve.gif", "org.webmproject.webp", "com.microsoft.bmp",
    ]
    struct Result {
        let data: Data
        let label: String
    }

    static func normalize(_ url: URL) -> Result? {
        guard CaptureRules.isImageFile(url),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .ubiquitousItemDownloadingStatusKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0, size <= CaptureRules.maxItemBytes,
              values.ubiquitousItemDownloadingStatus == nil || values.ubiquitousItemDownloadingStatus == .current,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let sourceType = CGImageSourceGetType(source) as String?,
              allowedImageTypes.contains(sourceType),
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= ImageEditRules.maxEditablePixels / height else { return nil }
        let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        let swaps = (5...8).contains(orientation)
        if sourceType == "public.png", orientation == 1,
           let data = try? Data(contentsOf: url), data.count <= CaptureRules.maxItemBytes {
            return Result(data: data, label: "\(width) × \(height)")
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: max(width, height)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        var output: [CFString: Any] = [:]
        if let dpi = props[swaps ? kCGImagePropertyDPIHeight : kCGImagePropertyDPIWidth] {
            output[kCGImagePropertyDPIWidth] = dpi
        }
        if let dpi = props[swaps ? kCGImagePropertyDPIWidth : kCGImagePropertyDPIHeight] {
            output[kCGImagePropertyDPIHeight] = dpi
        }
        CGImageDestinationAddImage(destination, image, output as CFDictionary)
        guard CGImageDestinationFinalize(destination), data.length <= CaptureRules.maxItemBytes else { return nil }
        return Result(data: data as Data, label: "\(image.width) × \(image.height)")
    }
}
