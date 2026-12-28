import Foundation
import WebKit

struct BreedEntry: Decodable {
  let id: String
  let name: String
}

struct Catalog: Decodable {
  struct Group: Decodable { let presets: [BreedEntry] }
  let species: [String: Group]

  init(root: URL) throws {
    let data = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
    self = try JSONDecoder().decode(Catalog.self, from: data)
  }

  func contains(_ species: String, _ json: String) -> Bool {
    guard json.utf8.count <= 65536,
          let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
          let id = object["preset"] as? String else { return false }
    return self.species[species]?.presets.contains(where: { $0.id == id }) == true
  }
}

@MainActor
final class EditorBridge: NSObject, WKScriptMessageHandlerWithReply {
  typealias Reply = (Any?, String?) -> Void
  typealias Export = (String, Data, @escaping Reply) -> Void
  private let catalog: Catalog
  private let defaults: UserDefaults
  private let export: Export
  private var epoch = 0
  var onChange: ((String, String) -> Void)?
  // Reuse the original macOS preference domain and dog key on upgrade.
  private let keys = ["dog": "voxelpup.desktop.dogJSON", "cat": "voxelpup.desktop.catJSON"]
  private let selected = "voxelPet.selected"
  var species: String { defaults.string(forKey: selected) == "cat" ? "cat" : "dog" }
  var breeds: [BreedEntry] { catalog.species[species]?.presets ?? [] }

  init(root: URL, defaults: UserDefaults = .standard, export: @escaping Export) throws {
    self.catalog = try Catalog(root: root)
    self.defaults = defaults
    self.export = export
  }

  func saved(_ kind: String) -> String {
    guard let key = keys[kind], let json = defaults.string(forKey: key),
          catalog.contains(kind, json) else { return "" }
    return json
  }

  func install(on config: WKWebViewConfiguration) {
    config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "voxelPet")
  }

  private var snapshot: [String: Any] {
    ["version": 1, "epoch": epoch, "species": species, "dog": saved("dog"), "cat": saved("cat")]
  }

  private func save(_ kind: String, _ json: String) {
    guard let key = keys[kind] else { return }
    defaults.set(json, forKey: key)
    defaults.set(kind, forKey: selected)
    onChange?(kind, json)
  }

  func select(_ kind: String, _ json: String, in webView: WKWebView?) {
    guard catalog.contains(kind, json) else { return }
    epoch += 1
    save(kind, json)
    webView?.callAsyncJavaScript("window.voxelPetEditor?.receive(selection)",
      arguments: ["selection": snapshot], in: nil, in: .page, completionHandler: nil)
  }

  func userContentController(_ userContentController: WKUserContentController,
                             didReceive message: WKScriptMessage,
                             replyHandler reply: @escaping Reply) {
    guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url,
          url.scheme == "voxelpup", url.host == "app", url.path == "/editor.html",
          let body = message.body as? [String: Any], body["version"] as? Int == 1 else {
      reply(nil, "Unsupported request")
      return
    }
    if body["type"] as? String == "ready" {
      epoch += 1
      reply(snapshot, nil)
      return
    }
    guard epoch > 0, body["epoch"] as? Int == epoch else {
      reply("stale", nil)
      return
    }
    switch body["type"] as? String {
    case "save":
      guard let kind = body["species"] as? String, let json = body["json"] as? String,
            catalog.contains(kind, json) else {
        reply(nil, "Invalid pet")
        return
      }
      save(kind, json)
      reply("saved", nil)
    case "exportFile":
      guard let filename = body["filename"] as? String,
            filename.range(of: #"^voxel(cat|pup)-[a-zA-Z0-9_-]{1,80}\.(glb|json)\z"#, options: .regularExpression) != nil,
            let base64 = body["base64"] as? String, base64.utf8.count <= 16 * 1024 * 1024,
            let data = Data(base64Encoded: base64),
            filename.hasSuffix(".glb") ? data.starts(with: "glTF".utf8) :
              catalog.contains(filename.hasPrefix("voxelcat-") ? "cat" : "dog", String(decoding: data, as: UTF8.self))
      else {
        reply(nil, "Invalid file")
        return
      }
      export(filename, data, reply)
    default: reply(nil, "Unsupported request")
    }
  }
}
