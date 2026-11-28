import CryptoKit
import Foundation

// Sets up IAM Roles Anywhere for Bedrock from inside the app: a private CA and a certificate for
// this Mac, a CloudFormation stack (trust anchor, a Bedrock-only role, a profile), AWS's signing
// helper, and the files RolesAnywhereCredentials reads. The pieces here have no UI, so they test.

// MARK: DER

/// Just enough DER to write two X.509 certificates.
enum DER {
    static func tlv(_ tag: UInt8, _ body: Data) -> Data {
        var out = Data([tag])
        let n = body.count
        if n < 0x80 {
            out.append(UInt8(n))
        } else {
            var len = withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) }
            while len.first == 0 { len.removeFirst() }
            out.append(0x80 | UInt8(len.count))
            out += len
        }
        return out + body
    }

    static func sequence(_ items: [Data]) -> Data { tlv(0x30, items.reduce(Data(), +)) }
    static func set(_ items: [Data]) -> Data { tlv(0x31, items.reduce(Data(), +)) }
    static func explicit(_ n: UInt8, _ body: Data) -> Data { tlv(0xA0 | n, body) }
    static func octets(_ body: Data) -> Data { tlv(0x04, body) }
    static func bits(_ body: Data, unused: UInt8 = 0) -> Data { tlv(0x03, Data([unused]) + body) }
    static func utf8(_ s: String) -> Data { tlv(0x0C, Data(s.utf8)) }
    static let `true` = tlv(0x01, Data([0xFF]))

    /// A positive INTEGER from big-endian bytes.
    static func integer(_ bytes: Data) -> Data {
        var b = bytes
        while b.count > 1, b.first == 0, b[b.startIndex + 1] & 0x80 == 0 { b.removeFirst() }
        if let first = b.first, first & 0x80 != 0 { b.insert(0, at: 0) }
        return tlv(0x02, b.isEmpty ? Data([0]) : b)
    }

    static func integer(_ n: Int) -> Data {
        integer(withUnsafeBytes(of: UInt64(n).bigEndian) { Data($0) })
    }

    static func oid(_ dotted: String) -> Data {
        let arcs = dotted.split(separator: ".").compactMap { UInt64($0) }
        var body = Data([UInt8(arcs[0] * 40 + arcs[1])])
        for arc in arcs.dropFirst(2) {
            var chunk = [UInt8(arc & 0x7F)]
            var rest = arc >> 7
            while rest > 0 { chunk.insert(UInt8(rest & 0x7F) | 0x80, at: 0); rest >>= 7 }
            body += chunk
        }
        return tlv(0x06, body)
    }

    /// UTCTime before 2050, GeneralizedTime after, as RFC 5280 asks.
    static func time(_ date: Date) -> Data {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        let year = Calendar(identifier: .gregorian).dateComponents(in: f.timeZone, from: date).year ?? 2000
        f.dateFormat = year < 2050 ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'"
        return tlv(year < 2050 ? 0x17 : 0x18, Data(f.string(from: date).utf8))
    }
}

// MARK: Certificates

/// A private CA and a certificate for this Mac, both ECDSA P-384 signed with SHA-384, shaped the
/// way IAM Roles Anywhere wants them (CA: basicConstraints CA:TRUE, keyCertSign and cRLSign;
/// the Mac's: CA:FALSE, digitalSignature, clientAuth).
public enum CertificateMaker {
    public struct Issued {
        public let certificatePEM: String
        public let privateKeyPEM: String
        public let der: Data
        let key: P384.Signing.PrivateKey
        let name: Data
        let keyID: Data
    }

    static let ecdsaSHA384 = DER.sequence([DER.oid("1.2.840.10045.4.3.3")])

    static func name(organization: String?, commonName: String) -> Data {
        var rdns: [Data] = []
        if let organization { rdns.append(DER.set([DER.sequence([DER.oid("2.5.4.10"), DER.utf8(organization)])])) }
        rdns.append(DER.set([DER.sequence([DER.oid("2.5.4.3"), DER.utf8(commonName)])]))
        return DER.sequence(rdns)
    }

    static func extensionItem(_ oid: String, critical: Bool = false, _ value: Data) -> Data {
        DER.sequence([DER.oid(oid)] + (critical ? [DER.true] : []) + [DER.octets(value)])
    }

    static func keyID(_ key: P384.Signing.PublicKey) -> Data {
        Data(Insecure.SHA1.hash(data: key.x963Representation))
    }

    static func serial() -> Data {
        var bytes = (0..<16).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = (bytes[0] & 0x7F) | 0x01   // positive and never zero
        return Data(bytes)
    }

    static func sign(tbs: Data, with key: P384.Signing.PrivateKey) throws -> Data {
        let signature = try key.signature(for: tbs).derRepresentation
        return DER.sequence([tbs, ecdsaSHA384, DER.bits(signature)])
    }

    static func tbs(serial: Data, issuer: Data, subject: Data, from: Date, to: Date,
                    publicKey: P384.Signing.PublicKey, extensions: [Data]) -> Data {
        DER.sequence([
            DER.explicit(0, DER.integer(2)),   // v3
            DER.integer(serial),
            ecdsaSHA384,
            issuer,
            DER.sequence([DER.time(from), DER.time(to)]),
            subject,
            publicKey.derRepresentation,
            DER.explicit(3, DER.sequence(extensions)),
        ])
    }

    public static func makeCA(commonName: String, organization: String = "On Air", days: Int = 731,
                              now: Date = Date()) throws -> Issued {
        let key = P384.Signing.PrivateKey()
        let subject = name(organization: organization, commonName: commonName)
        let id = keyID(key.publicKey)
        let body = tbs(serial: serial(), issuer: subject, subject: subject, from: now.addingTimeInterval(-300),
                       to: now.addingTimeInterval(Double(days) * 86400), publicKey: key.publicKey, extensions: [
                           extensionItem("2.5.29.19", critical: true, DER.sequence([DER.true, DER.integer(0)])),
                           extensionItem("2.5.29.15", critical: true, DER.bits(Data([0x06]), unused: 1)),   // keyCertSign, cRLSign
                           extensionItem("2.5.29.14", DER.octets(id)),
                       ])
        let der = try sign(tbs: body, with: key)
        return Issued(certificatePEM: pem(der, "CERTIFICATE"), privateKeyPEM: key.pemRepresentation, der: der,
                      key: key, name: subject, keyID: id)
    }

    public static func makeDevice(commonName: String, issuer ca: Issued, days: Int = 730,
                                  now: Date = Date()) throws -> Issued {
        let key = P384.Signing.PrivateKey()
        let subject = name(organization: nil, commonName: commonName)
        let id = keyID(key.publicKey)
        let body = tbs(serial: serial(), issuer: ca.name, subject: subject, from: now.addingTimeInterval(-300),
                       to: now.addingTimeInterval(Double(days) * 86400), publicKey: key.publicKey, extensions: [
                           extensionItem("2.5.29.19", critical: true, DER.sequence([])),                   // CA:FALSE
                           extensionItem("2.5.29.15", critical: true, DER.bits(Data([0x80]), unused: 7)),   // digitalSignature
                           extensionItem("2.5.29.37", DER.sequence([DER.oid("1.3.6.1.5.5.7.3.2")])),       // clientAuth
                           extensionItem("2.5.29.14", DER.octets(id)),
                           extensionItem("2.5.29.35", DER.sequence([DER.tlv(0x80, ca.keyID)])),
                       ])
        let der = try sign(tbs: body, with: ca.key)
        return Issued(certificatePEM: pem(der, "CERTIFICATE"), privateKeyPEM: key.pemRepresentation, der: der,
                      key: key, name: subject, keyID: id)
    }

    public static func pem(_ der: Data, _ label: String) -> String {
        let b64 = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN \(label)-----\n\(b64)\n-----END \(label)-----\n"
    }
}

// MARK: The plan

/// Everything the setup needs to know, from the sheet in Settings.
public struct RolesAnywherePlan: Equatable, Sendable {
    /// An AWS CLI profile that may create IAM roles and CloudFormation stacks. Used once.
    public var adminProfile: String
    public var region: String
    public var stackName: String
    public var commonName: String
    /// A Bedrock model or inference profile ID, or BedrockCatalog.automatic for the newest Claude Haiku.
    public var modelId: String
    public var configDir: URL

    public init(adminProfile: String, region: String, stackName: String = RolesAnywherePlan.defaultStack,
                commonName: String, modelId: String, configDir: URL) {
        self.adminProfile = adminProfile; self.region = region; self.stackName = stackName
        self.commonName = commonName; self.modelId = modelId; self.configDir = configDir
    }

    public static let defaultStack = "on-air-bedrock"

    /// Regions with Amazon Bedrock that On Air offers in Settings.
    public static let regions = ["us-east-1", "us-east-2", "us-west-2", "ca-central-1", "eu-central-1", "eu-west-1",
                                 "eu-west-3", "eu-north-1", "ap-northeast-1", "ap-southeast-1", "ap-southeast-2", "ap-south-1"]

    /// What's wrong with the plan, in words for the sheet, or nil.
    public var problem: String? {
        if adminProfile.isEmpty { return "Choose an AWS CLI profile." }
        if stackName.range(of: #"^[A-Za-z][A-Za-z0-9-]{0,49}$"#, options: .regularExpression) == nil {
            return "The stack name can have letters, numbers and hyphens, up to 50, starting with a letter."
        }
        if commonName.range(of: #"^[A-Za-z0-9._-]{1,64}$"#, options: .regularExpression) == nil {
            return "The certificate name can have letters, numbers, dots, hyphens and underscores."
        }
        if region.range(of: #"^[a-z]{2}(-[a-z]+)+-\d$"#, options: .regularExpression) == nil { return "Choose a Region." }
        return nil
    }

    /// A certificate name from the Mac's short user name.
    public static func defaultCommonName(user: String = NSUserName()) -> String {
        let safe = user.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "-" }.joined()
        return "\(safe.isEmpty ? "mac" : safe)-onair"
    }

    var common: [String] { ["--region", region, "--profile", adminProfile, "--output", "json"] }

    public var identityArguments: [String] { ["sts", "get-caller-identity"] + common }

    public func deployArguments(templateFile: URL, caPEM: String) -> [String] {
        ["cloudformation", "deploy", "--template-file", templateFile.path, "--stack-name", stackName,
         "--capabilities", "CAPABILITY_NAMED_IAM", "--no-fail-on-empty-changeset",
         "--tags", "Project=on-air",
         "--parameter-overrides", "CaCertificatePem=\(caPEM)", "CertificateCommonName=\(commonName)"] + common
    }

    public var outputsArguments: [String] {
        ["cloudformation", "describe-stacks", "--stack-name", stackName, "--query", "Stacks[0].Outputs"] + common
    }

    public var deleteArguments: [String] { ["cloudformation", "delete-stack", "--stack-name", stackName] + common }
    public var waitDeletedArguments: [String] {
        ["cloudformation", "wait", "stack-delete-complete", "--stack-name", stackName] + common
    }

    /// A path for a pasted shell command: $HOME instead of the home folder, in double quotes.
    public static func shellPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        var rest = path, prefix = ""
        if path == home || path.hasPrefix(home + "/") { prefix = "$HOME"; rest = String(path.dropFirst(home.count)) }
        for (a, b) in [("\\", "\\\\"), ("\"", "\\\""), ("$", "\\$"), ("`", "\\`")] { rest = rest.replacingOccurrences(of: a, with: b) }
        return "\"\(prefix)\(rest)\""
    }

    /// The commands to do it by hand, for people who'd rather not let the app use an admin profile.
    public func manualSteps(helper: URL) -> [ManualStep] {
        let dir = Self.shellPath(configDir.path), tool = Self.shellPath(helper.path)
        let shown = configDir.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let profile = adminProfile.isEmpty ? "ADMIN-PROFILE" : adminProfile
        return [
            ManualStep(title: "Make a private CA and a certificate for this Mac",
                       detail: "Uses OpenSSL, which comes with macOS. The last line deletes the CA's key, so no one can make another certificate. To renew in two years, do this again.",
                       command: """
                       mkdir -p \(dir) && cd \(dir) && chmod 700 .
                       openssl ecparam -name secp384r1 -genkey -noout -out ca.key
                       printf "[req]\\ndistinguished_name=dn\\n[dn]\\n[ca]\\nbasicConstraints=critical,CA:TRUE,pathlen:0\\nkeyUsage=critical,keyCertSign,cRLSign\\nsubjectKeyIdentifier=hash\\n[mac]\\nbasicConstraints=critical,CA:FALSE\\nkeyUsage=critical,digitalSignature\\nextendedKeyUsage=clientAuth\\n" > ext.cnf
                       openssl req -x509 -new -key ca.key -sha384 -days 731 -subj "/O=On Air/CN=On Air Bedrock CA" -config ext.cnf -extensions ca -out ca.pem
                       openssl ecparam -name secp384r1 -genkey -noout | openssl pkcs8 -topk8 -nocrypt -out key.pem && chmod 600 key.pem
                       openssl req -new -key key.pem -subj "/CN=\(commonName)" -config ext.cnf -out mac.csr
                       openssl x509 -req -in mac.csr -CA ca.pem -CAkey ca.key -CAcreateserial -sha384 -days 730 -extfile ext.cnf -extensions mac -out cert.pem
                       rm ca.key ca.srl mac.csr ext.cnf
                       """),
            ManualStep(title: "Create the stack in your AWS account",
                       detail: "Click Save Template… first, then run this in the folder you saved it to. The profile needs to create IAM roles; the role it makes can only list and call Bedrock models.",
                       command: """
                       aws cloudformation deploy --template-file roles-anywhere.yaml --stack-name \(stackName) \\
                         --capabilities CAPABILITY_NAMED_IAM --region \(region) --profile \(profile) \\
                         --parameter-overrides CaCertificatePem="$(cat \(dir)/ca.pem)" CertificateCommonName=\(commonName)
                       """),
            ManualStep(title: "Save the stack's outputs for On Air",
                       detail: "On Air reads the three ARNs and the Region from aws.json. The model is picked in Settings.",
                       command: """
                       aws cloudformation describe-stacks --stack-name \(stackName) --region \(region) --profile \(profile) \\
                         --query 'Stacks[0].Outputs' --output json | python3 -c 'import json,sys; o={x["OutputKey"]:x["OutputValue"] for x in json.load(sys.stdin)}; o.update(Region="\(region)", ModelId="\(modelId)"); print(json.dumps(o, indent=2))' > \(dir)/aws.json
                       """),
            ManualStep(title: "Get AWS's signing helper",
                       detail: "Version \(SigningHelper.version), checked against the SHA-256 that AWS publishes.",
                       command: """
                       curl -fL -o \(tool) \(SigningHelper.current.url.absoluteString)
                       [ "$(shasum -a 256 < \(tool) | cut -d' ' -f1)" = \(SigningHelper.current.sha256) ] && chmod 755 \(tool) && echo "Checked"
                       """),
            ManualStep(title: "Point On Air at the files",
                       detail: "Back in Settings > Calendar, choose IAM Roles Anywhere. Under Files, set the folder to \(shown) and the helper to \(helper.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")), then click Test.",
                       command: nil),
        ]
    }
}

public struct ManualStep: Equatable, Sendable, Identifiable {
    public var id: String { title }
    public let title: String
    public let detail: String
    public let command: String?
}

// MARK: Running it

public enum RolesAnywhereSetup {
    public enum Step: Int, CaseIterable, Sendable {
        case account, certificate, stack, helper, files, test

        public var label: String {
            switch self {
            case .account: return "Check the AWS account"
            case .certificate: return "Make a certificate for this Mac"
            case .stack: return "Create the role and trust anchor"
            case .helper: return "Get AWS's signing helper"
            case .files: return "Save the certificate and settings"
            case .test: return "Test Amazon Bedrock"
            }
        }
    }

    public struct Identity: Equatable, Sendable {
        public let account: String
        public let arn: String
        public init(account: String, arn: String) { self.account = account; self.arn = arn }
    }

    public struct Result: Sendable {
        public let helper: URL
        public let configDir: URL
        public let stackName: String
        public let region: String
    }

    /// Runs the AWS CLI with a profile and returns stdout, or throws its own words.
    static func aws(_ arguments: [String], timeout: TimeInterval = 120) throws -> Data {
        guard let cli = CLIProfileCredentials.cliPath else {
            throw OnAirError.notConfigured("The AWS CLI isn't installed. Get it from aws.amazon.com/cli, or with Homebrew: brew install awscli.")
        }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ToolPath.forCLI()
        env["AWS_PAGER"] = ""
        env.removeValue(forKey: "AWS_PROFILE")
        let r = try Subprocess.run(cli, arguments, environment: env, timeout: timeout)
        guard r.status == 0 else {
            let why = String(decoding: r.err.suffix(600), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw OnAirError.badReply(explain(why))
        }
        return r.out
    }

    /// The AWS CLI's message, with the next step for the common ones.
    public static func explain(_ message: String) -> String {
        let m = message.lowercased()
        if m.contains("token has expired") || m.contains("sso session") || m.contains("expiredtoken") {
            return "The profile's sign-in has expired. Sign in again (for example, aws sso login), then try again."
        }
        if m.contains("could not be found") && m.contains("profile") { return "That AWS CLI profile doesn't exist." }
        if m.contains("accessdenied") || m.contains("not authorized") {
            return "The profile isn't allowed to do this. It needs to create IAM roles, CloudFormation stacks and IAM Roles Anywhere resources. \(message)"
        }
        if m.contains("unable to locate credentials") { return "The profile has no credentials. Sign in with it in Terminal first." }
        return message.isEmpty ? "The AWS CLI failed." : message
    }

    public static func parseIdentity(_ data: Data) -> Identity? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = o["Account"] as? String, let arn = o["Arn"] as? String else { return nil }
        return Identity(account: account, arn: arn)
    }

    public static func parseOutputs(_ data: Data) -> [String: String] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var out: [String: String] = [:]
        for item in list { if let k = item["OutputKey"] as? String, let v = item["OutputValue"] as? String { out[k] = v } }
        return out
    }

    public static func identity(_ plan: RolesAnywherePlan) throws -> Identity {
        guard let id = parseIdentity(try aws(plan.identityArguments, timeout: 45)) else {
            throw OnAirError.badReply("The AWS CLI didn't say which account this is.")
        }
        return id
    }

    /// aws.json in the shape RolesAnywhereCredentials.Config reads.
    public static func configJSON(outputs: [String: String], region: String, modelId: String) throws -> Data {
        for key in ["TrustAnchorArn", "ProfileArn", "RoleArn"] where outputs[key]?.isEmpty ?? true {
            throw OnAirError.badReply("The stack has no \(key) output.")
        }
        let object: [String: String] = ["TrustAnchorArn": outputs["TrustAnchorArn"]!, "ProfileArn": outputs["ProfileArn"]!,
                                        "RoleArn": outputs["RoleArn"]!, "Region": region, "ModelId": modelId]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    /// Writes the files: the folder only you can open, and a key only you can read.
    public static func writeFiles(to dir: URL, config: Data, certificatePEM: String, keyPEM: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        func write(_ name: String, _ data: Data, _ mode: Int) throws {
            let url = dir.appendingPathComponent(name)
            try? fm.removeItem(at: url)
            guard fm.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: mode]) else {
                throw OnAirError.badReply("Couldn't write \(url.path).")
            }
        }
        try write("key.pem", Data(keyPEM.utf8), 0o600)
        try write("cert.pem", Data(certificatePEM.utf8), 0o644)
        try write("aws.json", config, 0o644)
    }

    /// Everything, in order. `progress` hears each step as it starts. The CA's private key never
    /// leaves memory: once the Mac's certificate is signed, no one can make another.
    public static func run(_ plan: RolesAnywherePlan, template: URL, helperDir: URL,
                           progress: @Sendable (Step) -> Void) async throws -> Result {
        if let problem = plan.problem { throw OnAirError.notConfigured(problem) }
        progress(.account)
        _ = try identity(plan)

        progress(.certificate)
        let ca = try CertificateMaker.makeCA(commonName: "On Air Bedrock CA (\(plan.commonName))")
        let mac = try CertificateMaker.makeDevice(commonName: plan.commonName, issuer: ca)

        progress(.stack)
        _ = try aws(plan.deployArguments(templateFile: template, caPEM: ca.certificatePEM), timeout: 900)
        let outputs = parseOutputs(try aws(plan.outputsArguments, timeout: 60))

        progress(.helper)
        let helper = try await SigningHelper.install(in: helperDir)

        progress(.files)
        var modelId = plan.modelId == BedrockCatalog.automatic ? BedrockCatalog.fallbackModel : plan.modelId
        try writeFiles(to: plan.configDir, config: try configJSON(outputs: outputs, region: plan.region, modelId: modelId),
                       certificatePEM: mac.certificatePEM, keyPEM: mac.privateKeyPEM)

        progress(.test)
        let credentials = RolesAnywhereCredentials(configDir: plan.configDir, helper: helper)
        // A new role can take a few seconds to be usable everywhere.
        var lastError: Error?
        for attempt in 0..<4 {
            do {
                if plan.modelId == BedrockCatalog.automatic,
                   let best = BedrockCatalog.pickAutomatic(try await BedrockCatalog.fetch(credentials: credentials, region: plan.region),
                                                           region: plan.region) {
                    modelId = best.id
                }
                let bedrock = BedrockClient(credentials: credentials, region: plan.region, modelId: modelId)
                _ = try await bedrock.ask("Reply with the single word OK.", maxTokens: 5)
                lastError = nil
                break
            } catch {
                lastError = error
                // A model nobody in the account has used: the admin profile's first call turns it
                // on (an AWS Marketplace subscription), then the role can call it too.
                if BedrockCatalog.needsFirstUse(error) {
                    let admin = BedrockClient(credentials: CLIProfileCredentials(profile: plan.adminProfile),
                                              region: plan.region, modelId: modelId)
                    _ = try? await admin.ask("Reply with the single word OK.", maxTokens: 5)
                }
                try? await Task.sleep(nanoseconds: UInt64(5 + attempt * 5) * 1_000_000_000)
            }
        }
        if let lastError { throw OnAirError.badReply(bedrockAdvice(lastError.localizedDescription)) }
        // aws.json keeps a model that works, for anything else that reads it.
        try writeFiles(to: plan.configDir, config: try configJSON(outputs: outputs, region: plan.region, modelId: modelId),
                       certificatePEM: mac.certificatePEM, keyPEM: mac.privateKeyPEM)
        return Result(helper: helper, configDir: plan.configDir, stackName: plan.stackName, region: plan.region)
    }

    public static func bedrockAdvice(_ message: String) -> String {
        let m = message.lowercased()
        if m.contains("use case") || m.contains("model access") || m.contains("not authorized to access this model")
            || m.contains("don't have access") {
            return "The role works, but this account can't use the model yet. In the Amazon Bedrock console, open Model access (for Anthropic models, send the one-time use case form), then click Test. \(message)"
        }
        return "Everything is set up, but the Bedrock test failed: \(message)"
    }

    /// Deletes the stack (with the same admin profile) and the files on this Mac.
    public static func remove(_ plan: RolesAnywherePlan) throws {
        _ = try aws(plan.deleteArguments, timeout: 60)
        _ = try aws(plan.waitDeletedArguments, timeout: 900)
        let fm = FileManager.default
        for name in ["key.pem", "cert.pem", "aws.json"] { try? fm.removeItem(at: plan.configDir.appendingPathComponent(name)) }
    }
}

// MARK: aws_signing_helper

/// AWS's credential helper for Roles Anywhere, pinned to a version and its published SHA-256
/// (docs.aws.amazon.com/rolesanywhere/latest/userguide/credential-helper.html).
public struct SigningHelper: Sendable {
    public static let version = "1.8.6"
    public let url: URL
    public let sha256: String

    public static let appleSilicon = SigningHelper(
        url: URL(string: "https://rolesanywhere.amazonaws.com/releases/\(version)/Aarch64/MacOS/Sonoma/aws_signing_helper")!,
        sha256: "56ee7a162249d0c2427e754ebcd6c9e5d672dc8b6a89623d67cfd4fd970e243c")
    public static let intel = SigningHelper(
        url: URL(string: "https://rolesanywhere.amazonaws.com/releases/\(version)/X86_64/MacOS/Sonoma/aws_signing_helper")!,
        sha256: "484443b80b0fccbbe33137326a30020614c634b3a2fa5456a1f39ec991f17b80")

    public static var current: SigningHelper {
        #if arch(arm64)
        return appleSilicon
        #else
        return intel
        #endif
    }

    public static func sha256(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads the helper into `dir` (or keeps the copy already there when it matches).
    public static func install(in dir: URL) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("aws_signing_helper")
        let pin = current
        if sha256(of: dest) == pin.sha256 { return dest }
        let (tmp, response) = try await URLSession.shared.download(from: pin.url)
        defer { try? fm.removeItem(at: tmp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw OnAirError.badReply("Couldn't download aws_signing_helper.")
        }
        guard sha256(of: tmp) == pin.sha256 else {
            throw OnAirError.badReply("The downloaded aws_signing_helper didn't match AWS's SHA-256, so On Air didn't use it.")
        }
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: tmp, to: dest)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        return dest
    }
}
