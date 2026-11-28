import AVFoundation
import Security
import XCTest
@testable import OnAirCore

/// IAM Roles Anywhere setup, the update checker, and the newer theme and alert pieces.
final class SetupTests: XCTestCase {
    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("onair-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    @discardableResult
    private func sh(_ command: String, in dir: URL) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", command]
        p.currentDirectoryURL = dir
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory()]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private var hasOpenSSL: Bool { FileManager.default.isExecutableFile(atPath: "/usr/bin/openssl") }

    // MARK: Certificates

    func testCertificatesVerifyAndCarryRolesAnywhereExtensions() throws {
        let ca = try CertificateMaker.makeCA(commonName: "On Air Bedrock CA (test)")
        let mac = try CertificateMaker.makeDevice(commonName: "test-onair", issuer: ca)
        XCTAssertNotNil(SecCertificateCreateWithData(nil, ca.der as CFData))
        XCTAssertNotNil(SecCertificateCreateWithData(nil, mac.der as CFData))
        XCTAssertTrue(mac.privateKeyPEM.hasPrefix("-----BEGIN PRIVATE KEY-----"))
        try XCTSkipUnless(hasOpenSSL, "no openssl")
        let dir = try temp()
        try ca.certificatePEM.write(to: dir.appendingPathComponent("ca.pem"), atomically: true, encoding: .utf8)
        try mac.certificatePEM.write(to: dir.appendingPathComponent("cert.pem"), atomically: true, encoding: .utf8)
        try mac.privateKeyPEM.write(to: dir.appendingPathComponent("key.pem"), atomically: true, encoding: .utf8)
        let (status, out) = try sh("openssl verify -purpose sslclient -CAfile ca.pem cert.pem", in: dir)
        XCTAssertEqual(status, 0, out)
        let (_, caText) = try sh("openssl x509 -noout -text -in ca.pem", in: dir)
        XCTAssertTrue(caText.contains("CA:TRUE"), caText)
        XCTAssertTrue(caText.contains("Certificate Sign, CRL Sign"), caText)
        XCTAssertTrue(caText.contains("ecdsa-with-SHA384"), caText)
        let (_, macText) = try sh("openssl x509 -noout -text -in cert.pem", in: dir)
        XCTAssertTrue(macText.contains("CA:FALSE"), macText)
        XCTAssertTrue(macText.contains("Digital Signature"), macText)
        XCTAssertTrue(macText.contains("TLS Web Client Authentication"), macText)
        XCTAssertTrue(macText.contains("CN=test-onair") || macText.contains("CN = test-onair"), macText)
        // The key matches the certificate.
        let (_, a) = try sh("openssl x509 -noout -pubkey -in cert.pem", in: dir)
        let (_, b) = try sh("openssl pkey -pubout -in key.pem", in: dir)
        XCTAssertEqual(a, b)
    }

    /// AWS's own helper reads the certificate and signs with the key (set ONAIR_SIGNING_HELPER to run).
    func testSigningHelperAcceptsTheFiles() throws {
        let helper = ProcessInfo.processInfo.environment["ONAIR_SIGNING_HELPER"] ?? ""
        try XCTSkipIf(helper.isEmpty, "set ONAIR_SIGNING_HELPER to the aws_signing_helper path")
        let ca = try CertificateMaker.makeCA(commonName: "On Air Bedrock CA (test)")
        let mac = try CertificateMaker.makeDevice(commonName: "test-onair", issuer: ca)
        let dir = try temp()
        try RolesAnywhereSetup.writeFiles(to: dir, config: Data("{}".utf8), certificatePEM: mac.certificatePEM, keyPEM: mac.privateKeyPEM)
        let (read, info) = try sh("'\(helper)' read-certificate-data --certificate cert.pem", in: dir)
        XCTAssertEqual(read, 0, info)
        XCTAssertTrue(info.contains(#""keyType":"EC""#), info)
        let (signed, out) = try sh("'\(helper)' sign-string --certificate cert.pem --private-key key.pem --digest SHA384 --format text < /dev/null", in: dir)
        XCTAssertEqual(signed, 0, out)
    }

    func testDERBasics() {
        XCTAssertEqual(DER.integer(0), Data([0x02, 0x01, 0x00]))
        XCTAssertEqual(DER.integer(Data([0x80])), Data([0x02, 0x02, 0x00, 0x80]))
        XCTAssertEqual(DER.oid("1.2.840.10045.4.3.3"), Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x03]))
        XCTAssertEqual(DER.tlv(0x04, Data(repeating: 1, count: 200)).prefix(3), Data([0x04, 0x81, 200]))
    }

    // MARK: The plan

    private func plan(_ model: String = "us.anthropic.claude-haiku-4-5-20251001-v1:0") -> RolesAnywherePlan {
        RolesAnywherePlan(adminProfile: "admin", region: "us-west-2", commonName: "test-onair", modelId: model,
                          configDir: URL(fileURLWithPath: "/tmp/onair-aws"))
    }

    func testPlanChecksItsInputs() {
        XCTAssertNil(plan().problem)
        XCTAssertNil(plan(BedrockCatalog.automatic).problem)
        var p = plan(); p.stackName = "bad name"
        XCTAssertNotNil(p.problem)
        p = plan(); p.adminProfile = ""
        XCTAssertNotNil(p.problem)
        XCTAssertTrue(RolesAnywherePlan.regions.contains("us-west-2"))
        XCTAssertEqual(RolesAnywherePlan.defaultCommonName(user: "Jane.Doe"), "jane-doe-onair")
    }

    func testDeployArgumentsMatchTheTemplate() throws {
        let args = plan().deployArguments(templateFile: URL(fileURLWithPath: "/t.yaml"), caPEM: "-----BEGIN CERTIFICATE-----\nAA==\n-----END CERTIFICATE-----\n")
        XCTAssertTrue(args.contains("CAPABILITY_NAMED_IAM"))
        XCTAssertEqual(Array(args.suffix(6)), ["--region", "us-west-2", "--profile", "admin", "--output", "json"])
        let template = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/roles-anywhere.yaml"), encoding: .utf8)
        for override in args where override.contains("=") && !override.hasPrefix("Project=") {
            let key = String(override.split(separator: "=", maxSplits: 1)[0])
            XCTAssertTrue(template.contains("  \(key):\n"), "template has no parameter \(key)")
        }
        for output in ["TrustAnchorArn", "ProfileArn", "RoleArn"] { XCTAssertTrue(template.contains("  \(output):\n")) }
        XCTAssertFalse(template.lowercased().contains("leo"))
        // The role may call Bedrock models and read the model lists, nothing else.
        XCTAssertTrue(template.contains("Default: \"*\""))
        XCTAssertTrue(template.contains("bedrock:ListInferenceProfiles"))
        let actions = template.components(separatedBy: "\n").filter { $0.contains("bedrock:") && !$0.contains("arn:") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        XCTAssertEqual(Set(actions), ["Action: bedrock:InvokeModel", "- bedrock:ListInferenceProfiles", "- bedrock:ListFoundationModels"])
    }

    func testOutputsBecomeTheConfigTheCredentialsRead() throws {
        let outputs = RolesAnywhereSetup.parseOutputs(Data("""
        [{"OutputKey":"TrustAnchorArn","OutputValue":"arn:aws:rolesanywhere:us-west-2:111122223333:trust-anchor/a"},
         {"OutputKey":"ProfileArn","OutputValue":"arn:aws:rolesanywhere:us-west-2:111122223333:profile/p"},
         {"OutputKey":"RoleArn","OutputValue":"arn:aws:iam::111122223333:role/on-air-bedrock-bedrock"}]
        """.utf8))
        let data = try RolesAnywhereSetup.configJSON(outputs: outputs, region: "us-west-2", modelId: "us.m")
        let cfg = try JSONDecoder().decode(RolesAnywhereCredentials.Config.self, from: data)
        XCTAssertEqual(cfg.RoleArn, "arn:aws:iam::111122223333:role/on-air-bedrock-bedrock")
        XCTAssertEqual(cfg.ModelId, "us.m")
        XCTAssertThrowsError(try RolesAnywhereSetup.configJSON(outputs: [:], region: "us-west-2", modelId: "us.m"))
        let id = RolesAnywhereSetup.parseIdentity(Data(#"{"UserId":"X","Account":"111122223333","Arn":"arn:aws:sts::111122223333:assumed-role/Admin/me"}"#.utf8))
        XCTAssertEqual(id?.account, "111122223333")
    }

    func testFilesAreWrittenPrivately() throws {
        let dir = try temp().appendingPathComponent("AWS")
        try RolesAnywhereSetup.writeFiles(to: dir, config: Data("{}".utf8), certificatePEM: "c", keyPEM: "k")
        let fm = FileManager.default
        XCTAssertEqual((try fm.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int), 0o700)
        XCTAssertEqual((try fm.attributesOfItem(atPath: dir.appendingPathComponent("key.pem").path)[.posixPermissions] as? Int), 0o600)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("key.pem"), encoding: .utf8), "k")
    }

    func testCommonCLIErrorsGetANextStep() {
        XCTAssertTrue(RolesAnywhereSetup.explain("Error when retrieving token from sso: Token has expired and refresh failed").contains("Sign in again"))
        XCTAssertTrue(RolesAnywhereSetup.explain("An error occurred (AccessDenied) when calling CreateRole").contains("isn't allowed"))
    }

    /// The by-hand OpenSSL commands work with the LibreSSL that ships with macOS.
    func testManualCertificateCommandsWork() throws {
        try XCTSkipUnless(hasOpenSSL, "no openssl")
        let dir = try temp().appendingPathComponent("by hand")
        var p = plan(); p.configDir = dir
        let steps = p.manualSteps(helper: dir.appendingPathComponent("aws_signing_helper"))
        XCTAssertEqual(steps.count, 5)
        let (status, out) = try sh(steps[0].command!, in: try temp())
        XCTAssertEqual(status, 0, out)
        let (ok, text) = try sh("openssl verify -CAfile ca.pem cert.pem && openssl x509 -noout -text -in cert.pem", in: dir)
        XCTAssertEqual(ok, 0, text)
        XCTAssertTrue(text.contains("TLS Web Client Authentication"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("ca.key").path))
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("key.pem").path)[.posixPermissions] as? Int), 0o600)
    }

    func testShellPathsQuoteAndUseHome() {
        XCTAssertEqual(RolesAnywherePlan.shellPath(NSHomeDirectory() + "/Library/Application Support/On Air"),
                       "\"$HOME/Library/Application Support/On Air\"")
        XCTAssertEqual(RolesAnywherePlan.shellPath("/tmp/a$b"), "\"/tmp/a\\$b\"")
    }

    // MARK: BUSY Bar sound

    /// Any speech format becomes 16-bit mono at 44.1 kHz: one second of 22.05 kHz stereo float is 88,200 bytes.
    func testSpeechBecomesTheBarsPCM() throws {
        let source = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 2))
        let half = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 11_025))
        half.frameLength = 11_025
        for ch in 0..<2 {
            for i in 0..<Int(half.frameLength) { half.floatChannelData![ch][i] = Float(sin(Double(i) * 2 * .pi * 440 / 22_050)) * 0.5 }
        }
        let pcm = BarSound.pcm(from: [half, half])
        XCTAssertEqual(Double(pcm.count), 88_200, accuracy: 900)
        XCTAssertEqual(BarSound.seconds(pcm), 1, accuracy: 0.02)
        let peak = pcm.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { abs(Int($0)) }.max() ?? 0 }
        XCTAssertGreaterThan(peak, 10_000)   // the tone survives, not silence
        XCTAssertTrue(BarSound.pcm(from: []).isEmpty)
    }

    // MARK: BUSY Bar address

    /// A full name goes out as its private IP (App Transport Security allows IPs), never as a public one.
    func testBarNameBecomesItsLocalAddress() {
        XCTAssertEqual(BusyBarClient.reachableHost(for: "busybar.example.net", lookup: { _ in "10.1.2.3" }), "10.1.2.3")
        XCTAssertEqual(BusyBarClient.reachableHost(for: "busybar.example.net", lookup: { _ in "192.168.1.9" }), "192.168.1.9")
        XCTAssertEqual(BusyBarClient.reachableHost(for: "busybar.example.net", lookup: { _ in "8.8.8.8" }), "busybar.example.net")
        XCTAssertEqual(BusyBarClient.reachableHost(for: "busybar.example.net", lookup: { _ in nil }), "busybar.example.net")
        for host in ["10.0.4.20", "busybar.local", "busybar"] {
            XCTAssertEqual(BusyBarClient.reachableHost(for: host, lookup: { _ in XCTFail("no lookup"); return nil }), host)
        }
        XCTAssertTrue(HostLookup.isPrivate("172.20.1.1"))
        XCTAssertFalse(HostLookup.isPrivate("172.32.1.1"))
        XCTAssertTrue(HostLookup.isPrivate("100.101.1.1"))
        XCTAssertFalse(HostLookup.isPrivate("100.128.0.1"))
        XCTAssertEqual(HostLookup.ipv4("localhost"), "127.0.0.1")
    }

    // MARK: Updates

    /// When the API's limit is used up, the Releases page's redirect gives the newest release.
    func testReleaseFromTheReleasesPage() {
        let r = Updates.releaseFromTagPage("https://github.com/\(Updates.repo)/releases/tag/v1.3.1")
        XCTAssertEqual(r?.version, "1.3.1")
        XCTAssertEqual(r?.tag, "v1.3.1")
        XCTAssertEqual(r?.assetName, "On-Air-1.3.1.zip")
        XCTAssertEqual(r?.assetDownload.absoluteString,
                       "https://github.com/\(Updates.repo)/releases/download/v1.3.1/On-Air-1.3.1.zip")
        XCTAssertNil(Updates.releaseFromTagPage("https://github.com/\(Updates.repo)/releases"))
        XCTAssertNil(Updates.releaseFromTagPage("https://example.com/\(Updates.repo)/releases/tag/v1.0"))
        XCTAssertNil(Updates.releaseFromTagPage("https://github.com/someone/else/releases/tag/v1.0"))
    }

    func testVersionsCompareByNumber() {
        XCTAssertTrue(Updates.isNewer("1.10.0", than: "1.9.2"))
        XCTAssertTrue(Updates.isNewer("1.1", than: "1.0.9"))
        XCTAssertFalse(Updates.isNewer("1.1.0", than: "1.1"))
        XCTAssertFalse(Updates.isNewer("1.0.0", than: "1.1.0"))
    }

    func testLatestReleaseNeedsTheAppZip() {
        let json = """
        {"tag_name":"v1.2.0","draft":false,"prerelease":false,"html_url":"https://github.com/o/r/releases/tag/v1.2.0",
         "body":"- Fixes","published_at":"2026-01-02T03:04:05Z",
         "assets":[{"name":"On-Air-1.2.0.zip.sha256","url":"https://api.github.com/a/1","browser_download_url":"https://github.com/d/1"},
                   {"name":"On-Air-1.2.0.zip","url":"https://api.github.com/a/2","browser_download_url":"https://github.com/d/2"}]}
        """
        let r = Updates.parseLatest(Data(json.utf8))
        XCTAssertEqual(r?.version, "1.2.0")
        XCTAssertEqual(r?.assetName, "On-Air-1.2.0.zip")
        XCTAssertEqual(r?.assetAPI.absoluteString, "https://api.github.com/a/2")
        XCTAssertNil(Updates.parseLatest(Data(json.replacingOccurrences(of: "\"prerelease\":false", with: "\"prerelease\":true").utf8)))
    }

    // MARK: Bedrock models

    private let profilesJSON = """
    {"inferenceProfileSummaries":[
     {"inferenceProfileId":"us.anthropic.claude-haiku-4-5-20251001-v1:0","status":"ACTIVE","models":[{"modelArn":"arn:aws:bedrock:us-east-1::foundation-model/anthropic.claude-haiku-4-5-20251001-v1:0"}]},
     {"inferenceProfileId":"global.anthropic.claude-haiku-4-5-20251001-v1:0","status":"ACTIVE","models":[{"modelArn":"arn:aws:bedrock:::foundation-model/anthropic.claude-haiku-4-5-20251001-v1:0"}]},
     {"inferenceProfileId":"us.anthropic.claude-haiku-5-5","status":"ACTIVE"},
     {"inferenceProfileId":"us.anthropic.claude-sonnet-4-5-20250929-v1:0","status":"ACTIVE"},
     {"inferenceProfileId":"us.amazon.nova-pro-v1:0","status":"ACTIVE"},
     {"inferenceProfileId":"us.twelvelabs.pegasus-1-5-v1:0","status":"ACTIVE"},
     {"inferenceProfileId":"us.amazon.titan-embed-v2","status":"ACTIVE"}]}
    """
    private let foundationJSON = """
    {"modelSummaries":[
     {"modelId":"anthropic.claude-haiku-4-5-20251001-v1:0","modelName":"Claude Haiku 4.5","providerName":"Anthropic","inputModalities":["TEXT","IMAGE"],"outputModalities":["TEXT"],"inferenceTypesSupported":["INFERENCE_PROFILE"],"modelLifecycle":{"status":"ACTIVE","startOfLifeTime":"2025-10-15T17:00:00+00:00"}},
     {"modelId":"anthropic.claude-haiku-5-5","modelName":"Claude Haiku 5.5","providerName":"Anthropic","inputModalities":["TEXT"],"outputModalities":["TEXT"],"inferenceTypesSupported":["INFERENCE_PROFILE"],"modelLifecycle":{"status":"ACTIVE","startOfLifeTime":"2026-10-07T10:00:00+00:00"}},
     {"modelId":"anthropic.claude-sonnet-4-5-20250929-v1:0","modelName":"Claude Sonnet 4.5","providerName":"Anthropic","inputModalities":["TEXT"],"outputModalities":["TEXT"],"inferenceTypesSupported":["INFERENCE_PROFILE"],"modelLifecycle":{"status":"LEGACY","endOfLifeTime":"2027-04-08T08:00:00+00:00"}},
     {"modelId":"amazon.nova-pro-v1:0","modelName":"Nova Pro","providerName":"Amazon","inputModalities":["TEXT","IMAGE"],"outputModalities":["TEXT"],"inferenceTypesSupported":["INFERENCE_PROFILE"],"modelLifecycle":{"status":"ACTIVE"}},
     {"modelId":"mistral.mistral-large-3-675b-instruct","modelName":"Mistral Large 3","providerName":"Mistral AI","inputModalities":["TEXT"],"outputModalities":["TEXT"],"inferenceTypesSupported":["ON_DEMAND"],"modelLifecycle":{"status":"ACTIVE"}},
     {"modelId":"amazon.nova-2-sonic-v1:0","modelName":"Nova 2 Sonic","providerName":"Amazon","inputModalities":["SPEECH"],"outputModalities":["SPEECH","TEXT"],"inferenceTypesSupported":["ON_DEMAND"],"modelLifecycle":{"status":"ACTIVE"}},
     {"modelId":"twelvelabs.pegasus-1-5-v1:0","modelName":"Pegasus v1.5","providerName":"TwelveLabs","inputModalities":["TEXT","VIDEO"],"outputModalities":["TEXT"],"inferenceTypesSupported":["INFERENCE_PROFILE"]},
     {"modelId":"amazon.titan-embed-v2","modelName":"Titan Embed","providerName":"Amazon","inputModalities":["TEXT"],"outputModalities":["EMBEDDING"]}]}
    """

    private func catalog(_ region: String = "us-west-2") -> [BedrockModel] {
        BedrockCatalog.merge(profiles: BedrockCatalog.parseProfiles(Data(profilesJSON.utf8)).profiles,
                             foundation: BedrockCatalog.parseFoundation(Data(foundationJSON.utf8)), region: region)
    }

    func testModelListCoversEveryProviderByName() {
        let models = catalog()
        XCTAssertEqual(models.map(\.id), [
            "us.anthropic.claude-haiku-5-5",                       // Anthropic first, newest first
            "global.anthropic.claude-haiku-4-5-20251001-v1:0",
            "us.anthropic.claude-haiku-4-5-20251001-v1:0",
            "us.anthropic.claude-sonnet-4-5-20250929-v1:0",
            "us.amazon.nova-pro-v1:0",                             // then Amazon
            "mistral.mistral-large-3-675b-instruct",               // then the rest, on demand too
        ])
        XCTAssertEqual(models[2].label, "Claude Haiku 4.5 (US)")
        XCTAssertEqual(models[5].label, "Mistral Large 3 (us-west-2)")
        XCTAssertEqual(models[5].provider, "Mistral AI")
        XCTAssertTrue(models[3].label.contains("retires"))   // legacy
        XCTAssertEqual(models[2].family, "haiku")
        XCTAssertEqual(models[2].version, [4, 5])
    }

    func testAutomaticPicksTheNewestHaikuThatIsntRetiring() {
        XCTAssertEqual(BedrockCatalog.pickAutomatic(catalog(), region: "us-west-2")?.id, "us.anthropic.claude-haiku-5-5")
        // In Europe with no EU Haiku listed, the global one.
        XCTAssertEqual(BedrockCatalog.pickAutomatic(catalog("eu-west-1"), region: "eu-west-1")?.id,
                       "global.anthropic.claude-haiku-4-5-20251001-v1:0")
        XCTAssertNil(BedrockCatalog.pickAutomatic([], region: "us-west-2"))
    }

    func testModelErrorsTriggerARefresh() {
        XCTAssertTrue(BedrockCatalog.isModelProblem(OnAirError.http(404, "Model not found")))
        XCTAssertTrue(BedrockCatalog.isModelProblem(OnAirError.http(400, "This model version has reached the end of its life.")))
        XCTAssertTrue(BedrockCatalog.isModelProblem(OnAirError.http(403, "User is not authorized to perform: bedrock:InvokeModel")))
        XCTAssertFalse(BedrockCatalog.isModelProblem(OnAirError.http(429, "Too many requests")))
        let marketplace = OnAirError.http(403, "Model access is denied due to IAM user or service role is not authorized to perform the required AWS Marketplace actions (aws-marketplace:ViewSubscriptions, aws-marketplace:Subscribe)")
        XCTAssertTrue(BedrockCatalog.needsFirstUse(marketplace))
        XCTAssertFalse(BedrockCatalog.isModelProblem(marketplace))
        XCTAssertEqual(BedrockCatalog.canonical([("type", "SYSTEM_DEFINED"), ("maxResults", "1000"), ("nextToken", "a/b=")]),
                       "maxResults=1000&nextToken=a%2Fb%3D&type=SYSTEM_DEFINED")
    }

    func testProfilesShowTheirAccounts() {
        let config = """
        [default]
        # credential_process = /x/creds --account 000000000000
        credential_process = /x/creds print --account 111122223333 --role Admin --format json
        [profile sso]
        sso_account_id = 444455556666
        [profile assumed]
        role_arn = arn:aws:iam::777788889999:role/Admin
        [profile old]
        credential_process = /x/creds --account=123412341234
        [profile keys]
        aws_access_key_id = X
        """
        XCTAssertEqual(CLIProfileCredentials.accounts(inConfig: config),
                       ["default": "111122223333", "sso": "444455556666", "assumed": "777788889999", "old": "123412341234"])
    }

    /// Reads the real lists with an AWS CLI profile (read-only). Set ONAIR_LIVE_AWS_PROFILE to run.
    /// The whole setup against a real account, then Remove: makes and deletes stack
    /// on-air-bedrock-e2e. Set ONAIR_LIVE_SETUP_PROFILE to an admin profile to run.
    func testLiveSetupAndRemove() async throws {
        let profile = ProcessInfo.processInfo.environment["ONAIR_LIVE_SETUP_PROFILE"] ?? ""
        try XCTSkipIf(profile.isEmpty, "set ONAIR_LIVE_SETUP_PROFILE")
        let dir = try temp()
        let plan = RolesAnywherePlan(adminProfile: profile, region: "us-west-2", stackName: "on-air-bedrock-e2e",
                                     commonName: "onair-e2e-test", modelId: BedrockCatalog.automatic,
                                     configDir: dir.appendingPathComponent("AWS"))
        let template = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/roles-anywhere.yaml")
        var removed = false
        defer { if !removed { try? RolesAnywhereSetup.remove(plan) } }
        let result = try await RolesAnywhereSetup.run(plan, template: template, helperDir: dir) { print("step:", $0.label) }
        let ra = RolesAnywhereCredentials(configDir: result.configDir, helper: result.helper)
        let cfg = try ra.config()
        print("model:", cfg.ModelId)
        XCTAssertTrue(cfg.RoleArn.hasSuffix(":role/on-air-bedrock-e2e-bedrock"))
        // The role can read the model list and call a model that isn't Claude.
        let models = try await BedrockCatalog.fetch(credentials: ra, region: "us-west-2")
        XCTAssertGreaterThan(models.count, 20)
        XCTAssertTrue(models.contains { $0.provider == "Amazon" })
        if let nova = models.first(where: { $0.id.hasPrefix("us.amazon.nova") && !$0.legacy }) {
            let reply = try await BedrockClient(credentials: ra, region: "us-west-2", modelId: nova.id).ask("Reply with OK.", maxTokens: 5)
            print("nova:", nova.id, reply)
        }
        try RolesAnywhereSetup.remove(plan)
        removed = true
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.configDir.appendingPathComponent("key.pem").path))
    }

    func testLiveModelList() async throws {
        let profile = ProcessInfo.processInfo.environment["ONAIR_LIVE_AWS_PROFILE"] ?? ""
        try XCTSkipIf(profile.isEmpty, "set ONAIR_LIVE_AWS_PROFILE")
        let models = try await BedrockCatalog.fetch(credentials: CLIProfileCredentials(profile: profile), region: "us-west-2")
        XCTAssertGreaterThan(models.count, 5)
        XCTAssertNotNil(BedrockCatalog.pickAutomatic(models, region: "us-west-2"))
        print("automatic:", BedrockCatalog.pickAutomatic(models, region: "us-west-2")!.label, "of", models.count)
    }

    // MARK: Alerts and themes

    func testPageTitlesAreSpokenAsSentences() {
        XCTAssertEqual(PageMail.spokenTitle("[prod] disk_full on host-12"), "prod disk full on host 12.")
        XCTAssertEqual(PageMail.spokenTitle("Is it down?"), "Is it down?")
        XCTAssertEqual(PageMail.spokenTitle("  "), "")
    }

    func testBuiltInThemesAreCopiedIntoTheThemesFolder() throws {
        let bundled = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Themes")
        let folder = try temp()
        // A theme of yours with a built-in slug stays yours.
        let mine = folder.appendingPathComponent("matrix")
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        try Data(#"{"formatVersion":1,"slug":"matrix","name":"My Matrix"}"#.utf8).write(to: mine.appendingPathComponent("theme.json"))
        let copied = ThemeLoader.syncBuiltIns(from: bundled, to: folder, build: "1 (1)")
        XCTAssertEqual(Set(copied), ["tng", "klingon", "bond", "borg"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("theme.schema.json").path))
        XCTAssertTrue(ThemeLoader.syncBuiltIns(from: bundled, to: folder, build: "1 (1)").isEmpty)   // nothing changed
        XCTAssertEqual(ThemeLoader.syncBuiltIns(from: bundled, to: folder, build: "1 (2)").count, 4)  // new build
        let (themes, errors) = ThemeLoader.loadAll(in: folder, builtIn: false)
        XCTAssertEqual(errors, [])
        XCTAssertEqual(themes.first { $0.slug == "bond" }?.isBuiltIn, true)
        XCTAssertEqual(themes.first { $0.slug == "matrix" }?.isBuiltIn, false)
        XCTAssertEqual(themes.first { $0.slug == "matrix" }?.name, "My Matrix")
    }

    func testKlingonTagIsPlainEnglish() {
        XCTAssertEqual(Themes.load("klingon").text.tag, "Klingon")
    }

    /// Timed like the film's sequence: a dark beat, a dot crosses, it opens into the barrel with
    /// the figure walking left inside it, he turns and fires, red runs down, and it all dims.
    func testBondBarrelWalksFiresAndBleeds() throws {
        let bond = Themes.load("bond")
        let e = try XCTUnwrap(bond.idle.effect)
        XCTAssertEqual(e.kind, .barrel)
        XCTAssertEqual(e.loopSeconds * Effects.barrelShare, Effects.barrelSeconds, accuracy: 0.05)
        func frame(_ seconds: Double) -> [RGB?] {
            var px = [RGB?](repeating: nil, count: SignGeometry.width * SignGeometry.height)
            Effects.draw(e, phase: seconds / Effects.barrelSeconds * Effects.barrelShare * e.loopSeconds, into: &px)
            return px
        }
        func litColumns(_ px: [RGB?]) -> [Int] { px.enumerated().filter { $0.element != nil }.map { $0.offset % SignGeometry.width } }
        let W = SignGeometry.width
        let black = RGB(r: 0, g: 0, b: 0), opening = e.colors[0]
        // A dark beat, then a small dot partway across.
        XCTAssertTrue(frame(0.5).allSatisfy { $0 == nil })
        let dot = litColumns(frame(3.0))
        XCTAssertGreaterThan(dot.count, 4)
        XCTAssertLessThan(dot.count, 30)
        XCTAssertLessThan((dot.max() ?? 0) - (dot.min() ?? 0), 12)
        // Walking: the barrel on the right, then further left.
        let walk = frame(6.0)
        XCTAssertGreaterThan(litColumns(walk).count, 100)
        func openingColumns(_ px: [RGB?]) -> [Int] { px.enumerated().filter { $0.element == opening }.map { $0.offset % W } }
        XCTAssertGreaterThan(openingColumns(walk).min() ?? 0, W / 2)
        XCTAssertLessThan(openingColumns(frame(7.5)).min() ?? 99, openingColumns(walk).min() ?? 0)   // moving left
        XCTAssertGreaterThan(walk.filter { $0 == black }.count, 15)            // the figure
        XCTAssertGreaterThan(walk.filter { $0 == opening }.count, 40)
        // Turned to face you, aiming the small pistol, then the shot's flash.
        XCTAssertTrue(frame(8.4).contains { $0 == e.colors[6] })
        XCTAssertTrue(frame(8.6).contains { $0 == e.colors[5] })
        // Red covers the screen, with the barrel showing through, then it all dims.
        XCTAssertTrue(frame(11.09).allSatisfy { $0 != nil && $0!.r > $0!.g })
        XCTAssertGreaterThan(Set(frame(11.09).compactMap { $0 }.map { "\($0.r),\($0.g),\($0.b)" }).count, 2)
        XCTAssertTrue(frame(11.95).allSatisfy { ($0?.r ?? 0) < 20 })
        // Then the words come back over a blank screen.
        XCTAssertTrue(frame(13.0).allSatisfy { $0 == nil })
        XCTAssertTrue(Effects.ownsScreen(e, phase: 0.3 * e.loopSeconds))
        XCTAssertFalse(Effects.ownsScreen(e, phase: 0.7 * e.loopSeconds))
    }
}

final class ToolPathTests: XCTestCase {
    func testNoExtraFoldersByDefault() {
        XCTAssertEqual(ToolPath.extraFolders(nil), [])
        XCTAssertEqual(ToolPath.forCLI(extra: []), "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        XCTAssertEqual(ToolPath.forServer(inherited: nil, extra: []), "/usr/bin:/bin:/usr/sbin:/sbin",
                       "no empty entry, which would mean the current folder")
    }

    func testExtraFoldersGoBeforeTheSystems() {
        let extra = ToolPath.extraFolders(" ~/tools/bin : /opt/x/bin::")
        XCTAssertEqual(extra, [NSHomeDirectory() + "/tools/bin", "/opt/x/bin"])
        XCTAssertEqual(ToolPath.forCLI(extra: extra),
                       "/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/tools/bin:/opt/x/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        XCTAssertEqual(ToolPath.forServer(inherited: "/a:/b", extra: ["/opt/x/bin"]), "/opt/x/bin:/usr/bin:/bin:/usr/sbin:/sbin:/a:/b")
    }
}
