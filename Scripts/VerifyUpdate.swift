import CryptoKit
import Foundation

// Public-key-only packaging checks. The Sparkle runtime verifies the feed again on each Mac.
func require(_ valid: Bool, _ error: String) {
    guard valid else {
        FileHandle.standardError.write(Data((error + "\n").utf8))
        exit(1)
    }
}

let args = CommandLine.arguments
guard args.count == 5, let rawKey = Data(base64Encoded: args[1]),
      let packageSignature = Data(base64Encoded: args[4]) else {
    print("Usage: VerifyUpdate <public-key> <feed> <package> <enclosure-signature>")
    exit(1)
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
let feed = try Data(contentsOf: URL(fileURLWithPath: args[2]))
let package = try Data(contentsOf: URL(fileURLWithPath: args[3]))

// Sparkle 2.10 signs the bytes before the final XML comment, including any signing warning.
guard let marker = feed.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards),
      let trailer = String(data: feed[marker.upperBound...], encoding: .utf8) else {
    print("Missing feed signature")
    exit(1)
}
let lines = trailer.split(separator: "\n")
guard lines.count == 3, lines[0].hasPrefix("edSignature: "), lines[2] == "-->",
      lines[1] == "length: \(marker.lowerBound)",
      let signature = Data(base64Encoded: String(lines[0].dropFirst("edSignature: ".count))) else {
    print("Malformed feed signature")
    exit(1)
}
let content = feed.prefix(marker.lowerBound)
require(key.isValidSignature(signature, for: content), "Invalid feed signature")
require(key.isValidSignature(packageSignature, for: package), "Invalid archive signature")
require(!key.isValidSignature(signature, for: content + Data([1])), "Accepted a modified feed")
require(!key.isValidSignature(packageSignature, for: package + Data([1])), "Accepted a modified archive")
print("Verified feed and archive signatures. Both tamper checks passed.")
