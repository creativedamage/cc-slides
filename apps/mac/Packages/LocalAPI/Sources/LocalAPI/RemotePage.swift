import Foundation

/// The web remote (`GET /remote`): one self-contained page, `Resources/remote.html`.
public enum RemotePage {
    static let html: Data = {
        guard let url = Bundle.module.url(forResource: "remote", withExtension: "html"),
              let data = try? Data(contentsOf: url) else {
            return Data("<!doctype html><title>Remote</title><p>The remote page is missing from this build.".utf8)
        }
        return data
    }()

    /// What `purpose` a remote pairs with, and the name its key gets ("Remote: Wayne's iPhone").
    public static let purpose = "remote"
    public static let tokenPrefix = "Remote: "
}
