#!/usr/bin/env swift

import CryptoKit
import Foundation

// MARK: - App Store Connect API CLI

//
// A general-purpose CLI for calling the App Store Connect API.
// Handles JWT generation automatically using the key at ~/.appstoreconnect/private_keys/
//
// Usage:
//   swift asc-api.swift <endpoint> [--method METHOD] [--body JSON] [--pretty]
//
// Examples:
//   swift asc-api.swift /v1/apps --pretty
//   swift asc-api.swift "/v1/builds?filter[app]=6760448353&filter[version]=55"
//   swift asc-api.swift /v1/appStoreVersionLocalizations/ID --method PATCH --body '{"data":{...}}'
//
// Env:
//   ASC_ISSUER_ID — Required. Your App Store Connect Issuer ID.

// MARK: - Argument parsing

let args = Array(CommandLine.arguments.dropFirst())

if args.isEmpty || args.contains("--help") || args.contains("-h") {
    let usage = """
    Usage: asc-api.swift <endpoint-path> [--method METHOD] [--body JSON] [--pretty]

    Calls the App Store Connect API. Handles JWT auth automatically.
    Default method is GET. Use --method PATCH/POST/DELETE for mutations.
    When --body is provided, Content-Type is set to application/json.

    Examples:
      swift asc-api.swift /v1/apps --pretty
      swift asc-api.swift "/v1/builds?filter[app]=APP_ID&filter[version]=55"
      swift asc-api.swift /v1/appStoreVersionLocalizations/ID --method PATCH \\
        --body '{"data":{"type":"appStoreVersionLocalizations","id":"ID","attributes":{"whatsNew":"text"}}}'

    Environment:
      ASC_ISSUER_ID  Required. Your App Store Connect Issuer ID.

    Key file:
      ~/.appstoreconnect/private_keys/AuthKey_<KeyID>.p8
    """
    print(usage)
    exit(0)
}

let endpoint = args.first!
let pretty = args.contains("--pretty")

var httpMethod = "GET"
if let methodIdx = args.firstIndex(of: "--method"), methodIdx + 1 < args.count {
    httpMethod = args[methodIdx + 1].uppercased()
}

var bodyData: Data?
if let bodyIdx = args.firstIndex(of: "--body"), bodyIdx + 1 < args.count {
    bodyData = Data(args[bodyIdx + 1].utf8)
}

// MARK: - Config

guard let issuerId = ProcessInfo.processInfo.environment["ASC_ISSUER_ID"], !issuerId.isEmpty else {
    fputs("Error: ASC_ISSUER_ID environment variable is not set.\n", stderr)
    fputs("Set it to your App Store Connect Issuer ID.\n", stderr)
    exit(1)
}

let keysDir = NSString(string: "~/.appstoreconnect/private_keys").expandingTildeInPath

guard FileManager.default.fileExists(atPath: keysDir) else {
    fputs("Error: Keys directory not found at \(keysDir)\n", stderr)
    exit(1)
}

let keyFiles: [String]
do {
    keyFiles = try FileManager.default.contentsOfDirectory(atPath: keysDir)
        .filter { $0.hasPrefix("AuthKey_") && $0.hasSuffix(".p8") }
} catch {
    fputs("Error: Cannot read keys directory: \(error.localizedDescription)\n", stderr)
    exit(1)
}

guard let keyFile = keyFiles.first else {
    fputs("Error: No AuthKey_*.p8 file found in \(keysDir)\n", stderr)
    exit(1)
}

let keyId = String(keyFile.dropFirst("AuthKey_".count).dropLast(".p8".count))
let pemString: String
do {
    pemString = try String(contentsOfFile: "\(keysDir)/\(keyFile)", encoding: .utf8)
} catch {
    fputs("Error: Cannot read key file: \(error.localizedDescription)\n", stderr)
    exit(1)
}

// MARK: - JWT generation

func base64urlEncode(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

func generateJWT() -> String {
    let now = Int(Date().timeIntervalSince1970)
    let headerJSON = #"{"alg":"ES256","kid":"\#(keyId)","typ":"JWT"}"#
    let payloadJSON = #"{"iss":"\#(issuerId)","iat":\#(now),"exp":\#(now + 1200),"aud":"appstoreconnect-v1"}"#

    let headerB64 = base64urlEncode(Data(headerJSON.utf8))
    let payloadB64 = base64urlEncode(Data(payloadJSON.utf8))
    let signingInput = "\(headerB64).\(payloadB64)"

    do {
        let privateKey = try P256.Signing.PrivateKey(pemRepresentation: pemString)
        let signature = try privateKey.signature(for: Data(signingInput.utf8))
        return "\(signingInput).\(base64urlEncode(signature.rawRepresentation))"
    } catch {
        fputs("Error: Failed to sign JWT: \(error)\n", stderr)
        exit(1)
    }
}

// MARK: - API request

let baseURL = "https://api.appstoreconnect.apple.com"
let fullURL: String
if endpoint.hasPrefix("http") {
    fullURL = endpoint
} else {
    fullURL = baseURL + endpoint
}

guard let url = URL(string: fullURL) else {
    fputs("Error: Invalid URL: \(fullURL)\n", stderr)
    exit(1)
}

var request = URLRequest(url: url)
request.httpMethod = httpMethod
request.setValue("Bearer \(generateJWT())", forHTTPHeaderField: "Authorization")

if let bodyData {
    request.httpBody = bodyData
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
}

let sem = DispatchSemaphore(value: 0)
var exitCode: Int32 = 0

URLSession.shared.dataTask(with: request) { data, response, error in
    defer { sem.signal() }

    if let error {
        fputs("Error: \(error.localizedDescription)\n", stderr)
        exitCode = 1
        return
    }

    guard let httpResponse = response as? HTTPURLResponse else {
        fputs("Error: No HTTP response\n", stderr)
        exitCode = 1
        return
    }

    guard let data else {
        fputs("Error: No data\n", stderr)
        exitCode = 1
        return
    }

    if httpResponse.statusCode >= 400 {
        fputs("HTTP \(httpResponse.statusCode)\n", stderr)
    }

    if pretty, let json = try? JSONSerialization.jsonObject(with: data),
       let prettyData = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
    {
        print(String(data: prettyData, encoding: .utf8) ?? "")
    } else {
        print(String(data: data, encoding: .utf8) ?? "")
    }

    if httpResponse.statusCode >= 400 {
        exitCode = 1
    }
}.resume()

sem.wait()
exit(exitCode)
