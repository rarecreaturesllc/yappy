// Verify a release using only the public Sparkle key pinned in the source tree.
// Run from the repository root with the feed and downloaded ZIP as arguments.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("Update verification failed — \(message)\n".utf8))
  exit(1)
}

guard CommandLine.arguments.count == 3 else {
  fail("Run swift scripts/verify-update.swift appcast.xml /path/to/yappy-version.zip")
}
let feedURL = URL(fileURLWithPath: CommandLine.arguments[1])
let archiveURL = URL(fileURLWithPath: CommandLine.arguments[2])
let sparkle = "http://www.andymatuschak.org/xml-namespaces/sparkle"
let repository = "https://github.com/rarecreaturesllc/yappy"
do {
  let plist = try Data(contentsOf: URL(fileURLWithPath: "Info.plist"))
  guard
    let info = try PropertyListSerialization.propertyList(from: plist, format: nil)
      as? [String: Any],
    let version = info["CFBundleShortVersionString"] as? String,
    let build = info["CFBundleVersion"] as? String,
    let encodedKey = info["SUPublicEDKey"] as? String,
    let keyData = Data(base64Encoded: encodedKey),
    let minimum = info["LSMinimumSystemVersion"] as? String,
    info["SUVerifyUpdateBeforeExtraction"] as? Bool == true,
    info["SUFeedURL"] as? String
      == "https://raw.githubusercontent.com/rarecreaturesllc/yappy/main/appcast.xml"
  else { fail("Unexpected app metadata or key") }
  let xml = try XMLDocument(contentsOf: feedURL, options: [.nodeLoadExternalEntitiesNever])
  guard let channel = xml.rootElement()?.elements(forName: "channel").first,
    channel.elements(forName: "link").first?.stringValue == repository,
    let item = channel.elements(forName: "item").first,
    item.elements(forLocalName: "version", uri: sparkle).first?.stringValue == build,
    item.elements(forLocalName: "shortVersionString", uri: sparkle).first?.stringValue == version,
    item.elements(forLocalName: "minimumSystemVersion", uri: sparkle).first?.stringValue == minimum,
    let enclosure = item.elements(forName: "enclosure").first,
    enclosure.attribute(forName: "url")?.stringValue
      == "\(repository)/releases/download/v\(version)/yappy-\(version).zip",
    let signatureString = enclosure.attribute(forLocalName: "edSignature", uri: sparkle)?
      .stringValue,
    let signature = Data(base64Encoded: signatureString)
  else { fail("Unexpected feed metadata, version, URL or signature") }
  let archive = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
  guard enclosure.attribute(forName: "length")?.stringValue == String(archive.count) else {
    fail("Archive length differs from the feed")
  }
  let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
  guard publicKey.isValidSignature(signature, for: archive) else {
    fail("The ZIP did not match the pinned Ed25519 key")
  }
  print("Verified yappy \(version) (\(build)), feed URL, package length and Sparkle signature")
  print("SHA-256", SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined())
} catch {
  fail(error.localizedDescription)
}
