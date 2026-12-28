import Foundation
import WebKit

final class LocalAssetSchemeHandler: NSObject, WKURLSchemeHandler {
  private let webRoot: URL

  init(webRoot: URL) {
    self.webRoot = webRoot.standardizedFileURL.resolvingSymlinksInPath()
    super.init()
  }

  func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
    guard let url = urlSchemeTask.request.url, url.scheme == "voxelpup", url.host == "app" else {
      urlSchemeTask.didFailWithError(NSError(domain: "VoxelPupScheme", code: 400))
      return
    }

    var relativePath = url.path
    if relativePath.hasPrefix("/") {
      relativePath.removeFirst()
    }
    if relativePath.isEmpty {
      relativePath = "editor.html"
    }

    let fileURL = webRoot.appendingPathComponent(relativePath).standardizedFileURL.resolvingSymlinksInPath()
    guard (["editor.html", "pet.html"].contains(relativePath) || relativePath.hasPrefix("assets/")),
          fileURL.path.hasPrefix(webRoot.path + "/"),
          let data = try? Data(contentsOf: fileURL) else {
      let response = HTTPURLResponse(
        url: url,
        statusCode: 404,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "text/plain; charset=utf-8"]
      )!
      urlSchemeTask.didReceive(response)
      urlSchemeTask.didReceive(Data("Not Found".utf8))
      urlSchemeTask.didFinish()
      return
    }

    let response = HTTPURLResponse(
      url: url,
      statusCode: 200,
      httpVersion: "HTTP/1.1",
      headerFields: [
        "Content-Type": mimeType(for: fileURL.pathExtension),
        "Content-Length": "\(data.count)",
        "Access-Control-Allow-Origin": "*",
        "Cache-Control": "no-cache",
      ]
    )!
    urlSchemeTask.didReceive(response)
    urlSchemeTask.didReceive(data)
    urlSchemeTask.didFinish()
  }

  func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

  private func mimeType(for ext: String) -> String {
    switch ext.lowercased() {
    case "html", "htm": return "text/html; charset=utf-8"
    case "js", "mjs": return "application/javascript; charset=utf-8"
    case "css": return "text/css; charset=utf-8"
    case "png": return "image/png"
    case "svg": return "image/svg+xml"
    case "json": return "application/json; charset=utf-8"
    case "wasm": return "application/wasm"
    default: return "application/octet-stream"
    }
  }
}
