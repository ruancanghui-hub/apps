import CoreGraphics

extension SocialPlatform {
    var videoSize: CGSize {
        switch self {
        case .rednote: CGSize(width: 1080, height: 1440)
        case .bilibili: CGSize(width: 1920, height: 1080)
        case .x: CGSize(width: 1600, height: 900)
        case .facebook, .douyin, .kuaishou, .youtube: CGSize(width: 1080, height: 1920)
        }
    }

    func captionBelow(at index: Int) -> Bool {
        switch self {
        case .douyin: index == 3
        case .kuaishou: index == 0 || index == 2
        case .facebook: index == 1 || index == 3
        case .youtube: false
        default: index == 1
        }
    }

    var posterSize: CGSize { CGSize(width: videoSize.width * 2, height: videoSize.height * 2) }
}
