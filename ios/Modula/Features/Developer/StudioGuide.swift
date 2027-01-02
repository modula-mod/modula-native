import Foundation

/// The signed-in signing workspace. The server independently checks every action.
extension StudioTool {
    static func sections(for handle: String) -> [Self] {
        allCases.filter { $0 != .guide && $0.visible(to: handle) }
    }

    static func shortcuts(for handle: String) -> [Self] {
        let sections = sections(for: handle)
        return ([Self.accounts] + sections.filter { ![.overview, .publishing, .accounts].contains($0) })
            .filter { $0.visible(to: handle) }
    }

    var hint: String {
        switch self {
        case .overview: "Check publishing activity and next steps."
        case .programme: "Manage your developer profile, membership and publishers."
        case .publishing: "Prepare products, connect a repository and manage releases."
        case .packages: "Check files, review device requirements or download a package."
        case .codes: "Invite testers or redeem a code."
        case .accounts: "Find a handle, create a profile and manage access."
        case .builders: "Review memberships, sources and product requests."
        case .grants: "Issue, pause or revoke access and inspect the audit history."
        case .approval: "Inspect release facts and approve an exact candidate."
        case .recovery: "Check Vault, the signing runner and recovery steps."
        case .verification: "Review applicant statements and decision history."
        case .security: "Set up an authenticator or confirm your identity."
        case .guide: "Follow a release from enrolment to installation."
        }
    }
}

struct StudioActivity: Equatable, Sendable {
    let profile: String?
    let programme: String?
    let products: Int?
    let builds: Int?
    let releases: Int?
    let pendingReviews: Int?
    let destination: StudioTool
    let next: String

    init(_ board: JSONValue, account: String) throws {
        guard !account.isEmpty, case .object = board,
              board["profile"] == .null || board["profile"]?["accountId"]?.string == account,
              board["programme"]?["accountId"]?.string.map({ $0 == account }) ?? true
        else { throw StudioFailure.account }
        func count(_ key: String) -> Int? {
            guard let value = board["counts"]?[key]?.number, value >= 0 else { return nil }
            return Int(exactly: value)
        }
        profile = board["profile"]?["status"]?.string
        programme = board["programme"]?["state"]?.string
        products = count("products")
        builds = count("builds")
        releases = count("releases")
        pendingReviews = count("pendingReviews")
        destination = profile == "ACTIVE" && programme == "ACTIVE" ? .publishing : .programme
        if board["profile"] == .null { next = "Create your developer profile" }
        else if profile != "ACTIVE" { next = "Review your profile status" }
        else if programme == nil { next = "Join the Builder Programme" }
        else if programme != "ACTIVE" { next = "Review your membership" }
        else if products == 0 { next = "Create your first product" }
        else { next = "Manage products and releases" }
    }
}

enum StudioGuide {
    enum Kind: String, CaseIterable {
        case reactNative = "React Native", module = "Module", panel = "Panel", game = "Game", other = "Other"

        var detail: String {
            switch self {
            case .module: "Select Module. After installation, open it, use a feature, close it and reopen it."
            case .panel: "Select Panel. After installation, add it to a supported surface and check its controls."
            case .game: "Use a Game manifest. Check that the device supports the required engine and all shared runtime packages."
            case .reactNative: "Use the module SDK. Build and verify iOS, Android and web bundles. A private iPhone import only tests the iOS build."
            case .other: "Use the kind declared in the manifest. Check host support for that extension point before releasing."
            }
        }
    }

    enum Role: String, CaseIterable {
        case all = "All", builder = "Builder", operatorRole = "Operator", approver = "Approver"
        case founder = "Founder", tester = "Tester", everyone = "Everyone"
    }

    struct Step: Identifiable {
        let id: Int
        let role: Role
        let title: String
        let detail: String
        let tool: StudioTool
        let action: String
        let offersLocalImport: Bool

        init(_ number: Int, _ role: Role, _ title: String, _ detail: String, _ tool: StudioTool, _ action: String,
             offersLocalImport: Bool = false) {
            self.id = number
            self.role = role
            self.title = title
            self.detail = detail
            self.tool = tool
            self.action = action
            self.offersLocalImport = offersLocalImport
        }
    }

    static func steps(role: Role, query: String) -> [Step] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return all.filter { step in
            (role == .all || step.role == .everyone || role == step.role) &&
            (text.isEmpty || [step.title, step.detail, step.action].contains { $0.localizedCaseInsensitiveContains(text) })
        }
    }

    static let all: [Step] = [
        Step(1, .everyone, "Sign in to Modula", "Check the handle on Overview. Developer Studio uses your current Modula account. Switching accounts clears local tests.", .overview, "Open overview"),
        Step(2, .operatorRole, "Confirm your identity", "Set up an authenticator in Security if needed. Store recovery codes privately and confirm a fresh six-digit code before a sensitive change.", .security, "Open security"),
        Step(3, .builder, "Create a developer profile", "Enter your public display name, an optional biography and website. Save the profile.", .programme, "Edit my profile"),
        Step(4, .operatorRole, "Give someone a profile", "Confirm your identity. Find the exact handle in Accounts and check the account ID. Under Profile, enter a display name and audit reason. The developer still enrols personally.", .accounts, "Find an account"),
        Step(5, .builder, "Request membership", "Choose Enrol in Builder Programme. A pending application needs another operator to review it.", .programme, "Open Builder Programme"),
        Step(6, .operatorRole, "Review the application", "Find the pending membership, check the account ID and record the reason. Activate only an eligible builder. Check publisher ownership and namespace separately.", .builders, "Review memberships"),
        Step(7, .builder, "Register a publisher", "Check your existing links before registering. Request verification of the namespace that contains the product ID.", .programme, "View publishers"),
        Step(8, .builder, "Create a module or panel", "In My publishing, choose Create a module or panel. Pick a surface and publisher, enter a unique product ID and the GitHub repository, then add one checklist item per line. For a private preview, turn on iPhone test build and choose Build private package.", .publishing, "Open My publishing"),
        Step(9, .builder, "Choose who can install", "Turn off iPhone test build and build a private package for your beta version. Choose Set up this product. Keep the audience Private for your team or choose Beta for invited testers. Save the draft and check the audience before connecting the source.", .publishing, "Set up a product"),
        Step(10, .builder, "Load a product manifest", "Use Add a product to select modula.product.json. Check the ID, kind, publisher and audience. You can also create a module or panel here. Save a draft.", .publishing, "Load a manifest"),
        Step(11, .builder, "Check a React Native build", "Choose the original .modula or .tgz file. Check the package and three bundle digests against the build you intended to test.", .packages, "Check a React Native package"),
        Step(12, .tester, "Try a private iOS build", "In Debug, choose Test on this iPhone for a compatible private package. For a test ZIP, unzip in Files and select the iOS bundle and JSON descriptor together in Local RN import.", .packages, "Check a test package", offersLocalImport: true),
        Step(13, .builder, "Connect GitHub", "Select the product and open Product setup. Confirm the repository and branch, connect the source, then commit the control proof at the exact path shown.", .publishing, "Connect a source"),
        Step(14, .builder, "Request activation", "In Product setup choose Activate. Submit a reason for the review. The operator must verify the source and namespace.", .publishing, "Open product requests"),
        Step(15, .operatorRole, "Verify and activate", "Check publisher ownership, namespace, GitHub proof and the product request. Approve only after verifying the evidence.", .builders, "Open governance"),
        Step(16, .operatorRole, "Issue signing access", "Review the publisher and builder IDs, scope and term. Enter an audit reason. A probationary grant allows previews only. Never grant to yourself.", .grants, "Manage grants"),
        Step(17, .builder, "Build directly from main", "Select an active Private or Beta product in My publishing. Choose Build from main, then Build private copy. Your verified repository needs committed iOS, Android and web bundles. Compare the commit and digest, then save the .modula file. This path creates no GitHub tag or release.", .publishing, "Choose a product"),
        Step(18, .builder, "Submit a beta from main", "Check the version, artwork, screenshots, release notes, links and permissions. Commit your changes and choose Check beta from main. Confirm your identity and compare the commit, digest and audience before submitting for review. If main changes, check again.", .publishing, "Check a beta"),
        Step(19, .builder, "Submit a Studio beta", "For a generated checklist, return to Create a module or panel. Turn off iPhone test build. Enter the support page and release notes, then choose Check beta candidate. Confirm your identity and verify the revision, repository and digest. Tap Create prerelease and submit for review. Studio creates a private GitHub prerelease and starts validation.", .publishing, "Open My publishing"),
        Step(20, .builder, "Check the release files", "Choose the original package and matching provenance together. Check the repository, commit, version and package SHA-256.", .packages, "Check a package"),
        Step(21, .builder, "Choose a GitHub release", "Select an eligible release with the package and provenance. Check the repository and immutable tag before creating a job. Eligible Studio products can also build from main without a GitHub release.", .publishing, "Select the release"),
        Step(22, .builder, "Validate the release", "Save the job ID and request validation. Refresh, check permissions and share the job ID with the independent approver.", .publishing, "Check job status"),
        Step(23, .approver, "Check the exact candidate", "Load the job. Inspect its publisher, commit, package hash, approval facts and permission changes. Record the evidence reference and approve only the reviewed digest.", .approval, "Review a release"),
        Step(24, .founder, "Check Vault before signing", "Confirm your identity and check the latest runner report. Keep recovery shares, private keys and tokens on the trusted operator console.", .recovery, "Open Vault recovery"),
        Step(25, .builder, "Request an online signature", "Refresh the approved job. Verify the version, package digest, audience and permissions before asking the runner to sign.", .publishing, "Open release jobs"),
        Step(26, .builder, "Publish the verified release", "Wait for independent verification. Check the receipt and exact release again before requesting publication to Product Hub.", .publishing, "Open publication"),
        Step(27, .builder, "Invite a tester if needed", "Choose the product and optional release, set the validity and use limits and share the code privately. Revoke unused invitations.", .codes, "Manage codes"),
        Step(28, .builder, "Prepare game dependencies", "Check the game engine, required runtime versions and all dependency packages. Resolve missing or incompatible dependencies before inviting testers.", .publishing, "Check my release"),
        Step(29, .tester, "Check a device", "Enter the product, version, platform and installed Modula version. Check the plan for missing dependencies and required space.", .packages, "Check a package plan"),
        Step(30, .tester, "Install on another account", "On an eligible second account, redeem the invitation if required. Find the verified version in Product Hub and test opening, updating and removal.", .codes, "Redeem a code"),
        Step(31, .tester, "Download the installed version", "Use the installing account. Load installed packages, compare the version and digest, and save the verified archive to Files.", .packages, "Download a package"),
        Step(32, .founder, "Review identity applications", "Open the queue and read the applicant’s statement and history. Choose an action, enter a reason if required, and confirm with your authenticator. Check the decision before submitting. If the connection drops, reload the history before taking another action.", .verification, "Open identity verification")
    ]
}
