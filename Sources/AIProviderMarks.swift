import AppKit
import SwiftUI

// Use the preset identity, never a model name, user-entered label or protocol.
extension AIProviderPreset {
    var markName: String? {
        switch self {
        case .openAI: return "openai"
        case .claude: return "anthropic"
        case .deepSeek: return "deepseek"
        case .gemini: return "gemini"
        case .qwen: return "bailian"
        case .silicon: return "siliconcloud"
        case .router: return "openrouter"
        case .ollama: return "ollama"
        case .studio: return "lmstudio"
        case .llama: return "llamacpp"
        case .custom: return nil
        }
    }

    // Keep the vector representations. The source viewports range from 1em to
    // 600px, while AppKit menus use the image's intrinsic size in points.
    private static let marks: [Self: NSImage] = {
        var loaded = [Self: NSImage]()
        for preset in allCases {
            guard let name = preset.markName,
                  let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "ProviderMarks"),
                  let image = NSImage(contentsOf: url), image.isValid else { continue }
            image.size = NSSize(width: 16, height: 16)
            image.isTemplate = true
            loaded[preset] = image
        }
        return loaded
    }()

    var markImage: NSImage? { Self.marks[self] }

    var menuImage: Image {
        if let image = markImage { return Image(nsImage: image).renderingMode(.template) }
        return Image(systemName: self == .custom ? "slider.horizontal.3" : "square.dashed")
    }

    // Balance outline and solid silhouettes inside a shared 22-point column.
    var rowMarkSize: CGFloat {
        switch self {
        case .ollama: return 21
        case .deepSeek, .studio: return 20
        case .custom: return 15
        default: return 18
        }
    }
}
