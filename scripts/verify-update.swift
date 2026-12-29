// Verify both signatures independently, using only the app's pinned public key.
import Foundation
import CryptoKit

func require(_ ok: Bool, _ reason: String) {
    if !ok { fputs("Update rejected: \(reason)\n", stderr); exit(1) }
}
func read(_ index: Int) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[index]))
}
require(CommandLine.arguments.count == 4, "expected Info.plist, appcast.xml and archive")
let info = try PropertyListSerialization.propertyList(from: read(1), format: nil) as! [String: Any]
let repo = "https://github.com/ayala/LG-Mac-Display"
require(info["SUFeedURL"] as? String == repo + "/releases/latest/download/appcast.xml", "unexpected feed")
require(info["SURequireSignedFeed"] as? Bool == true &&
        info["SUVerifyUpdateBeforeExtraction"] as? Bool == true &&
        info["SUSignedFeedFailureExpirationInterval"] as? Int == 0, "missing signature policy")
let version = info["CFBundleShortVersionString"] as! String
let build = info["CFBundleVersion"] as! String
let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: info["SUPublicEDKey"] as! String)!)
let feed = try read(2)
guard let marker = feed.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards) else {
    require(false, "unsigned feed"); exit(1)
}
let xml = feed.prefix(upTo: marker.lowerBound)
let fields = String(decoding: feed[marker.upperBound...], as: UTF8.self).split(separator: "\n")
require(fields.count == 3 && fields[0].hasPrefix("edSignature: ") &&
        fields[1] == "length: \(xml.count)" && fields[2] == "-->", "invalid signing block")
func verify(_ signature: String, _ bytes: Data, _ label: String) {
    guard let raw = Data(base64Encoded: signature), key.isValidSignature(raw, for: bytes) else {
        require(false, "invalid " + label + " signature"); return
    }
}
verify(String(fields[0].dropFirst("edSignature: ".count)), xml, "feed")
let doc = try XMLDocument(data: xml, options: [.nodeLoadExternalEntitiesNever])
let items = try doc.nodes(forXPath: "/rss/channel/item")
require(items.count == 1, "expected a single release")
let item = items[0] as! XMLElement
func value(_ name: String) -> String? { item.elements(forName: name).first?.stringValue }
require(value("sparkle:version") == build && value("sparkle:shortVersionString") == version, "version mismatch")
let files = item.elements(forName: "enclosure")
require(files.count == 1, "expected a single enclosure")
func attribute(_ name: String) -> String? { files[0].attribute(forName: name)?.stringValue }
let filename = URL(fileURLWithPath: CommandLine.arguments[3]).lastPathComponent
require(attribute("url") == repo + "/releases/download/v" + version + "/" + filename, "unexpected download URL")
let archive = try read(3)
require(attribute("length") == String(archive.count), "size mismatch")
verify(attribute("sparkle:edSignature") ?? "", archive, "archive")
print("Verified fork feed, build \(build), download URL and signed archive.")
