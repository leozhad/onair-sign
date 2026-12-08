import AppKit
import OnAirCore
import SwiftUI

private let rolesAnywhereDocs = URL(string: "https://docs.aws.amazon.com/rolesanywhere/latest/userguide/introduction.html")!

/// Settings > Calendar > Amazon Bedrock, when IAM Roles Anywhere is chosen.
struct RolesAnywhereRows: View {
    @ObservedObject var model: AppModel
    let profiles: [String]
    var accounts: [String: String] = [:]
    @AppStorage(Prefs.Key.awsConfigDir) private var awsDir = Prefs.rolesAnywhereFolder
    @AppStorage(Prefs.Key.signingHelper) private var helper = ""
    @AppStorage(Prefs.Key.raStack) private var stack = ""
    @AppStorage(Prefs.Key.raRegion) private var stackRegion = ""
    @AppStorage(Prefs.Key.awsProfile) private var cliProfile = "default"
    @State private var showSetup = false
    @State private var showManual = false
    @State private var confirmRemove = false
    @State private var removing = false
    @State private var removeError: String?

    var body: some View {
        LabeledContent("Setup") {
            Text(status).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        HStack {
            Button(isSetUp ? "Set Up Again…" : "Set Up…") { showSetup = true }
                .help("Make a certificate and a Bedrock-only role in your AWS account")
            Button("Set Up by Hand…") { showManual = true }
                .help("Step-by-step commands, if you'd rather not let On Air use an admin profile")
            Spacer()
            if !stack.isEmpty {
                Button(removing ? "Removing…" : "Remove…", role: .destructive) { confirmRemove = true }
                    .disabled(removing)
            }
        }
        if let removeError { Text(removeError).font(.callout).foregroundStyle(.orange).textSelection(.enabled) }
        DisclosureGroup("Files") {
            TextField("Folder", text: $awsDir, prompt: Text(Prefs.rolesAnywhereFolder))
            TextField("aws_signing_helper", text: $helper, prompt: Text("/path/to/aws_signing_helper"))
        }
        .sheet(isPresented: $showSetup) { RolesAnywhereSetupSheet(model: model, profiles: profiles, accounts: accounts) }
        .sheet(isPresented: $showManual) {
            RolesAnywhereManualSheet(plan: RolesAnywhereSetupSheet.plan(profile: "", region: Prefs.string(Prefs.Key.bedrockRegion),
                                                                        modelId: Prefs.string(Prefs.Key.bedrockModel)))
        }
        .alert("Remove IAM Roles Anywhere?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("On Air will delete the stack “\(stack)” in \(stackRegion) (its role, trust anchor and profile) with the AWS CLI profile “\(Prefs.string(Prefs.Key.raAdminProfile))”, and delete the certificate and key on this Mac. Bedrock will use your AWS CLI profile again.")
        }
    }

    private var isSetUp: Bool {
        FileManager.default.fileExists(atPath: Prefs.expand(awsDir).appendingPathComponent("aws.json").path)
    }

    private var status: String {
        if !stack.isEmpty { return "Stack \(stack) in \(stackRegion)" }
        if isSetUp { return "Using the files in \(awsDir)" }
        return "Not set up"
    }

    private func remove() {
        removing = true
        removeError = nil
        Task {
            do { try await model.removeRolesAnywhere() } catch { removeError = "Couldn't remove it: \(error.localizedDescription)" }
            removing = false
        }
    }
}

/// The automated path: one sheet that checks the account, explains what will happen, and then
/// shows each step as it runs.
struct RolesAnywhereSetupSheet: View {
    @ObservedObject var model: AppModel
    let profiles: [String]
    var accounts: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss

    enum Phase: Equatable { case form, running, done, failed(String) }

    @State private var profile = ""
    @State private var region = Prefs.string(Prefs.Key.bedrockRegion)
    @State private var modelId = Prefs.string(Prefs.Key.bedrockModel)
    @State private var stackName = RolesAnywherePlan.defaultStack
    @State private var commonName = RolesAnywherePlan.defaultCommonName()
    @State private var identity: RolesAnywhereSetup.Identity?
    @State private var identityError: String?
    @State private var checking = false
    @State private var phase: Phase = .form
    @State private var step: RolesAnywhereSetup.Step?
    @State private var showManual = false

    static func plan(profile: String, region: String, modelId: String, stackName: String = RolesAnywherePlan.defaultStack,
                     commonName: String = RolesAnywherePlan.defaultCommonName()) -> RolesAnywherePlan {
        RolesAnywherePlan(adminProfile: profile, region: region, stackName: stackName, commonName: commonName,
                          modelId: modelId, configDir: Prefs.expand(Prefs.rolesAnywhereFolder))
    }

    private var plan: RolesAnywherePlan {
        Self.plan(profile: profile, region: region, modelId: modelId, stackName: stackName, commonName: commonName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.tint)
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Set Up IAM Roles Anywhere").font(.headline)
                    Text("On Air makes a certificate for this Mac and a role in your AWS account that can only call models on Amazon Bedrock. Then it uses the certificate to get credentials that last an hour. No long-lived keys are stored.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if phase == .form { form } else { progress }

            HStack {
                HelpLink(destination: rolesAnywhereDocs)
                if phase == .form || isFailed {
                    Button("Set Up by Hand…") { showManual = true }
                }
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: 540)
        .sheet(isPresented: $showManual) { RolesAnywhereManualSheet(plan: plan) }
        .onAppear {
            if profile.isEmpty {
                let current = Prefs.string(Prefs.Key.awsProfile)
                profile = profiles.contains(current) ? current : profiles.contains("default") ? "default" : profiles.first ?? ""
            }
            if !RolesAnywherePlan.regions.contains(region) { region = "us-west-2" }
            checkAccount()
        }
        .interactiveDismissDisabled(phase == .running)
    }

    private var isFailed: Bool { if case .failed = phase { return true }; return false }

    // MARK: The form

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Picker("Set up with:", selection: $profile) {
                    if profiles.isEmpty { Text("No AWS CLI profiles").tag("") }
                    ForEach(profiles, id: \.self) { Text(AWSProfileLabel.text($0, accounts)).tag($0) }
                }
                .onChange(of: profile) { _, _ in checkAccount() }
                LabeledContent("Account:") {
                    if checking {
                        ProgressView().controlSize(.small)
                    } else if let identity {
                        Text("\(identity.account) · \(identity.arn.split(separator: ":").last.map(String.init) ?? "")")
                            .textSelection(.enabled)
                    } else {
                        Text(identityError ?? "—").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Picker("Region:", selection: $region) {
                    ForEach(RolesAnywherePlan.regions, id: \.self) { Text($0).tag($0) }
                }
                DisclosureGroup("Names") {
                    TextField("Stack:", text: $stackName)
                    TextField("Certificate:", text: $commonName)
                }
            }
            Text("Any profile the AWS CLI knows works; the role goes in that profile's account. It needs to create IAM roles and CloudFormation stacks. On Air uses it only for setup, and to remove the setup later.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Numbered(1, "A private CA signs a certificate for this Mac. The CA's key is then thrown away, so no one can make another certificate.")
                    Numbered(2, "A CloudFormation stack, \(stackName) in \(region), adds a trust anchor, a profile and a role that can only list and call Bedrock models. You pick the model in Settings, and can switch later without setting up again.")
                    Numbered(3, "AWS's aws_signing_helper \(SigningHelper.version) is downloaded and checked against AWS's SHA-256.")
                    Numbered(4, "The certificate and key are saved in \(AppModel.tildePath(plan.configDir)). Only you can read the key.")
                    Numbered(5, "On Air tests Bedrock with the model chosen in Settings, then uses the new role for titles.")
                }
                .padding(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text("What happens")
            }
            if let problem = plan.problem, !profile.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
        }
    }

    // MARK: Progress

    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(RolesAnywhereSetup.Step.allCases, id: \.self) { s in
                HStack(spacing: 8) {
                    icon(for: s).frame(width: 18)
                    Text(s.label).foregroundStyle(state(of: s) == .pending ? .secondary : .primary)
                }
            }
            switch phase {
            case .running:
                Text("Creating the stack can take a few minutes. Keep this window open.")
                    .font(.callout).foregroundStyle(.secondary)
            case .done:
                Text("Done. On Air now gets Bedrock credentials with this Mac's certificate. The certificate lasts two years; click Set Up Again to renew it.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            case .failed(let why):
                Text(why).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            case .form:
                EmptyView()
            }
        }
        .padding(.leading, 52)
    }

    private enum StepState { case pending, running, done, failed }

    private func state(of s: RolesAnywhereSetup.Step) -> StepState {
        guard let step else { return .pending }
        if phase == .done || s.rawValue < step.rawValue { return .done }
        if s == step { return isFailed ? .failed : .running }
        return .pending
    }

    @ViewBuilder private func icon(for s: RolesAnywhereSetup.Step) -> some View {
        switch state(of: s) {
        case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        switch phase {
        case .form:
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Set Up") { start() }
                .keyboardShortcut(.defaultAction)
                .disabled(identity == nil || plan.problem != nil || checking)
        case .running:
            Button("Cancel") {}.disabled(true)
            Button("Set Up") {}.disabled(true)
        case .done:
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        case .failed:
            Button("Close", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Try Again") { start() }.keyboardShortcut(.defaultAction)
        }
    }

    private func checkAccount() {
        identity = nil
        identityError = nil
        if ProcessInfo.processInfo.arguments.contains("--demo") {   // screenshots: no AWS calls
            identity = RolesAnywhereSetup.Identity(account: "111122223333", arn: "arn:aws:sts::111122223333:assumed-role/Admin/you")
            return
        }
        guard !profile.isEmpty else { identityError = "Add a profile with the AWS CLI first (aws configure)."; return }
        checking = true
        let p = plan
        Task {
            let result = await Task.detached { Result { try RolesAnywhereSetup.identity(p) } }.value
            guard p.adminProfile == profile else { return }   // the picker moved on
            checking = false
            switch result {
            case .success(let id): identity = id
            case .failure(let error): identityError = error.localizedDescription
            }
        }
    }

    private func start() {
        phase = .running
        step = .account
        let p = plan
        Task {
            do {
                try await model.setUpRolesAnywhere(p) { s in Task { @MainActor in step = s } }
                phase = .done
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

private struct Numbered: View {
    let n: Int
    let text: String
    init(_ n: Int, _ text: String) { self.n = n; self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(n).").monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

/// The guided path: the same steps as commands to paste into Terminal, with a Copy button each.
struct RolesAnywhereManualSheet: View {
    let plan: RolesAnywherePlan
    @Environment(\.dismiss) private var dismiss
    @State private var saveError: String?

    var body: some View {
        let helper = Prefs.expand(Prefs.rolesAnywhereFolder).appendingPathComponent("aws_signing_helper")
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Set Up IAM Roles Anywhere by Hand").font(.headline)
                Text("Run these in Terminal. Replace ADMIN-PROFILE with an AWS CLI profile that can create IAM roles and CloudFormation stacks. Nothing here stores a long-lived key.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(plan.manualSteps(helper: helper).enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(i + 1)")
                                .font(.callout.bold()).monospacedDigit()
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(.quaternary))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(step.title).font(.callout.bold())
                                Text(step.detail).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let command = step.command { CommandBlock(command: command) }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(height: 380)
            if let saveError { Text(saveError).font(.callout).foregroundStyle(.orange) }
            HStack {
                HelpLink(destination: rolesAnywhereDocs)
                Button("Save Template…") { saveTemplate() }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    private func saveTemplate() {
        guard let template = AppModel.rolesAnywhereTemplate else { saveError = "The template is missing from the app."; return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "roles-anywhere.yaml"
        panel.message = "Save the CloudFormation template for IAM Roles Anywhere."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: template, to: url)
            saveError = nil
        } catch {
            saveError = "Couldn't save it: \(error.localizedDescription)"
        }
    }
}

private struct CommandBlock: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top) {
            ScrollView(.horizontal) {
                Text(command)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(8)
            }
            Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
                Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
            }
            .controlSize(.small)
            .padding(6)
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
    }
}
