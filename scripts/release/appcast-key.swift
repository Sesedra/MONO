// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

// Checks a signature the way the application will: with its public key alone.
//
//   swift appcast-key.swift verify <public key> <signature> <file>
//   swift appcast-key.swift feed <public key> <appcast.xml>
//
// Independent of Sparkle's own tools, so that a mistake of key is seen before
// publishing and not on the users' Macs.
import CryptoKit
import Foundation

func stop(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 3, let raw = Data(base64Encoded: arguments[1]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
else { stop("usage: verify <public key> <signature> <file> | feed <public key> <appcast.xml>") }

switch arguments[0] {
case "verify" where arguments.count == 4:
    guard let signature = Data(base64Encoded: arguments[2]),
          let data = try? Data(contentsOf: URL(fileURLWithPath: arguments[3]), options: .mappedIfSafe)
    else { stop("nothing to verify") }
    if !key.isValidSignature(signature, for: data) { stop("the signature does not match the application's public key") }
case "feed" where arguments.count == 3:
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: arguments[2])),
          let start = data.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards),
          let end = data.range(of: Data("-->".utf8), in: start.upperBound..<data.endIndex)
    else { stop("the feed is not signed") }
    var facts: [String: String] = [:]
    for line in String(decoding: data[start.upperBound..<end.lowerBound], as: UTF8.self).split(separator: "\n") {
        let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2 { facts[parts[0]] = parts[1] }
    }
    let content = data[..<start.lowerBound]
    guard facts["length"] == String(content.count), let signature = Data(base64Encoded: facts["edSignature"] ?? ""),
          key.isValidSignature(signature, for: content)
    else { stop("the signature of the feed does not match the application's public key") }
default: stop("unknown command")
}
