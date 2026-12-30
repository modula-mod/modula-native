# Sign and publish on iPhone

From **Product Hub**, open the menu and choose **Developer Studio → Sign and publish**. If you are editing a local project, return to the project list first. Check the handle below your activity. Your local draft stays on your phone until you explicitly send product details.

## Find a tool

Tap **Workspace menu** in the top right of Overview to switch sections. Your account determines which actions appear. GreenField checks permission again when you use them. Changing the appearance or signing out here applies to the whole app.

| Signing website section | What to do on iPhone |
| --- | --- |
| Overview | Check activity and use the next step for your profile, membership or product. |
| Builder Programme | Save your profile, enrol, check publisher access, claim a namespace or accept a transfer. |
| My publishing | Create a module or panel, import a manifest, connect GitHub, request activation or open a release job. |
| Packages | Inspect a local archive or save an eligible installed package to Files. Local React Native testing requires a Debug build. |
| Install codes | Create a limited invitation, check uses, revoke it or redeem a code. |
| Accounts | Enter a handle, tap **Find account** and verify the account ID. Choose Profile, Membership, Publisher access, Signing grants or Inventory. |
| Builder governance | Review applications, ownership, namespace, source verification, activation and transfer requests. |
| Signing grants | Check the publisher and recipient. Issue, suspend, resume or revoke a grant and review its history. |
| Release approval | Open the exact job, inspect its release digest and record an independent decision. |
| Vault recovery | Check service health and follow the operator instructions. Recovery secrets stay off the phone. |
| Security | Enrol an authenticator and confirm your identity for sensitive changes. |

Open **Step-by-step guide** from Developer Studio even before signing in. Pick a product type and search the 31 steps by role or text. Tap a step's action to open its tool when signed in. Filtering by role changes the instructions you see and leaves permissions unchanged.

## Connect GitHub on iPhone

1. If **Sign in to Modula** appears, use your Modula account first. Return to **Developer Studio → GitHub repositories**.
2. To try a public project, type its GitHub owner under **Browse public projects** and tap **Show public repositories**. You can also paste a public repository address and choose **Look up repository**. Neither action asks for GitHub credentials.
3. For selected private projects, tap **Sign in to GitHub** and then **Copy code and open GitHub**. Enter only the code you just requested at `github.com/login/device`. Check the GitHub account and app before approving. Return to Modula. If a repository is missing, check the app installation and selected repositories with its owner, then refresh.
4. Choose a repository. Check the owner, visibility and default branch. Tap **Read modula.product.json** to preview a root manifest. Choose the product and review the private draft before saving it. For an existing product, use **Product setup → Choose from GitHub → Use this repository**.
5. Commit the proof shown by Modula on the selected branch. **Check committed proof on GitHub** compares the file at a specific commit. An operator must still verify the source. GreenField needs its own repository access. This phone connection never gives the server your GitHub token.

The app reopens a valid GitHub session on the same iPhone and Modula account. Access is stored in the device Keychain while signed in and expires within eight hours. Sign in again after expiry. **Disconnect** removes local access. Revoke the app in GitHub settings to end its authorization there. Switching Modula accounts does not transfer access.

### One-time setup for the app maintainer

1. [Register a GitHub App](https://github.com/settings/apps/new). Enable [device flow](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app#using-the-device-flow-to-generate-a-user-access-token) and expiring user access tokens. This reader needs no webhook. Request read-only Metadata and [Contents](https://docs.github.com/en/rest/repos/contents#get-repository-content) permissions.
2. Install the app for the intended user or organisation. Select only repositories that should be visible. The user must also have access.
3. Set `MODULA_GITHUB_CLIENT_ID` to the public Client ID in `ios/Configuration/Debug.local.xcconfig` and `ios/Configuration/Release.local.xcconfig`, or supply the equivalent Xcode build settings. Optionally set `MODULA_GITHUB_APP_SLUG` to the name after `github.com/apps/` for the install link. Rebuild the app. Never put a client secret, private key or personal token in these files.
4. Test approval, cancellation, disconnected public lookup, expiry and switching Modula accounts. Verify a repository outside the installation stays unavailable when private. If the Client ID is empty, the sign-in action is unavailable. Public lookup and manual entry still work.

## Build from the main branch without a GitHub release

1. Open **Developer Studio → My publishing**. Select your active private or beta product and tap **Build from main**.
2. In **Product setup**, connect and verify the private repository on `main` first. The server operator must enable its read-only source. Use a React Native module or panel with the three production bundles, a versioned SDK and the inventory committed alongside `modula.product.json`.
3. Tap **Build private copy**. Check the commit and archive digest, then choose **Save .modula to Files**. This archive is unsigned and for private inspection only.
4. For an eligible beta, tap **Check beta from main**. Check the version, commit, audience and release digest. **Confirm identity**, acknowledge this candidate and tap **Submit this build for review**. A change to main during review means checking the new candidate again.
5. Choose **Open release job**. Wait for independent approval. Request the online signature and check the verification receipt before publishing to the selected audience. Use an install code for beta testers.

No GitHub tag, release or upload is needed for this path. Development manifests remain development builds. A repository with only source code needs a separate isolated build for its platform bundles. The phone and the signing runner never run repository build scripts.

## Make a checklist module or panel

1. From **My publishing**, choose **Create a module or panel**. Your profile and membership must be active. Select a publisher, choose Module or Panel and enter your title. Use a new product ID in your verified namespace, a private repository and a version like `0.1.0-beta.1`.
2. Enter one checklist item per line, up to 32. The starter resets progress when the screen closes. Use only material you can share under MIT. **Build private package** sends the recipe to the server. It uses a reviewed template and does not write to GitHub. After the phone checks all three bundles, choose **Save .modula to Files**.
3. Choose **Set up this product**. Keep Private for owners or choose Beta if other testers will install by code. Confirm the draft and follow the GitHub verification and activation steps below. Your operator must enable this product and repository for server staging and issue a signing grant.
4. Return to the creator with the same details. Add a support and privacy URL and release notes. Choose **Check beta candidate**. Review the repository, revision and release SHA-256. The release archive wraps its files under `package/`, so it has a different hash from the local .modula.
5. Confirm your identity. **Create prerelease and submit for review** writes to the approved private repository. Open the returned job, then follow steps 3–5 under **Request a server signature**. If the repository or recipe changes, prepare and review the new candidate first.

The same creator is available under **My publishing** on the signing site after rollout. It supports the checklist starter only. A compatible runtime is required to launch an installed package.

## Try a package without publishing

For a new checklist, open **Create a module or panel** in Debug. Select **iPhone test build** and build a private package. Version 0.0.0 is reserved for that preview. The beta version and release notes remain in the editor. Choose **Test on this iPhone**, check the ID, permissions and iOS digest, then choose **Import and open** or **Import only**. Switching off the test option clears the preview and restores the beta form. Public release approval remains a separate action.

### Test an existing package on iPhone

1. In a Debug build, open **Settings → Runtime diagnostics → Local RN import**. For a private development archive, choose one `.modula` file. Eligible archives also offer **Test on this iPhone** in Developer Studio.
2. For the website’s test ZIP, unzip it in Files first. Set **Placement** to Module, Tab or Panel. Tap **Choose a package or bundle pair** and select the JavaScript bundle and matching JSON descriptor from the same folder together.
3. Check the name, version, placement, digest, permissions and record collections. An existing copy may be replaced. Choose **Discard selection** to leave it untouched. These unsigned tests run code on the phone, so only use files you trust.
4. Choose **Import and open as module** for Calculator, or **Import only** to save it for later. Check that 2 + 3 gives 5. Close the sheet and verify the import is still listed. Choose **Uninstall → Cancel** and open it again. Only **Uninstall → Uninstall** should remove the copy and its settings. Verify a switched account cannot see the previous selection.

### Restore a local Studio project

In **Developer Studio → Projects**, open a saved project. Compare **Draft version** with **Installed on this iPhone**. Install one version, edit it and choose **Build a new local version**. Close the running module before restoring. Tap **Restore** and check both versions. Cancel to leave the current copy alone, or confirm and use **Open installed version**. Product Hub should show the restored version. The draft stays at the newer version. A missing, changed or incompatible build cannot be restored. These actions do not publish anything.

### Check a release archive

1. Save a generator-built MPS 1.1 React Native archive to Files. Open **Packages → Choose package**. Select the original `.modula` or `.tgz` file, up to 50 MiB.
2. Check the version, package digest, bundle-set digest and three platform sizes. This reads the archive locally without running it. It does not prove a trusted publisher or an installed release.
3. For an existing GitHub release, use **Check provenance and device**. Select both the original `.tgz` and `.provenance.json` in one picker. Check the commit, tag and SHA-256. No account data or files are sent by this comparison.
4. To compare with the registry, choose the platform and enter the installed Modula version. **Check package plan** sends the product ID, versions and platform. Check the required packages and storage. Private drafts have no public plan.
5. For a release you have already installed, **Download installed packages → Verify and save to Files** retrieves the exact package through GreenField. You need an enabled, eligible installation and approved permissions. A revoked release, changed descriptor or digest mismatch stops export.

## Join and prepare a product

1. Open **Builder Programme**, save a developer profile and choose **Enrol in Builder Programme**. Refresh after an operator approves it.
2. Under **Security**, use your own authenticator. Save recovery codes in a safe place before leaving the setup sheet. Use **Confirm identity** before a sensitive operation. Keep passwords and codes out of support messages, evidence and audit reasons.
3. Check your publishers, organisations and verified namespace. You can register a publisher and submit a namespace claim. Publisher ownership, programme membership and signing grants are separate.
4. In **My publishing**, choose **Add a product or import a manifest**. Import `modula.product.json`, a product list or an inspected package. Imports create private drafts only after you confirm. For an existing product, select it from **Products and source control**. Creating a second product with the same ID will fail.
5. In **Product setup**, connect the GitHub repository and the branch. Commit the displayed proof as `.well-known/modula-signing-source.json` on that branch. Ask another operator to verify the source. Refresh, request activation with a reason and wait for approval.
6. For a transfer, name the recipient by account ID. They accept the request ID under **Builder Programme**. An operator decides the request. Reverify the repository and request reactivation before starting a new release.
7. For private testing, issue a time-limited invitation under **Install codes**. Save the single-use display securely. A tester redeems the code with the product ID. You can review usage and revoke a code. A code cannot authorize a signature.

## Request a server signature

1. For a manually uploaded release, use a supported, active public product with a verified GitHub source and a current standard publisher grant. A local package or a private RN draft cannot be submitted directly to Vault.
2. Attach the unchanged package and provenance to a published GitHub release. Select the exact tag with **Use release** or enter the connected repository and tag under **Create release job**. Check both fields, then confirm **Create release job**. Choose **Validate release** when available and refresh the status. You can also find a job by ID. Cancel and resume are available only in the states permitted by GreenField.
3. Give the job ID to an eligible release approver. They open **Release approval**, check the exact package, commit, permissions, candidate digest and evidence reference, then confirm. The builder cannot approve their own release. Changing the account or leaving the foreground clears the decision.
4. Refresh the product. Review the digest, commit and requested permissions. Select **Request online signature**, then confirm. The runner uses Vault. The app receives no private key. Wait for verification and refresh again.
5. Check the verification receipt and publisher grant. Choose **Request publication** only when GreenField permits it. Confirm the selected audience and refresh until the job says **Published**. Check availability from another eligible account and install the exact version in Product Hub.

## Operator tools

The operator menu follows the signing website's handle hints. GreenField checks your authenticated account and permissions on every request. Use **Accounts** for exact-handle lookup and profile creation, **Builder governance** for membership, publisher access, namespace, repository and product decisions, and **Signing grants** for bounded grants and their history. Check the subject and publisher before confirming. Renewals use a fresh issuance when eligible. Self-grants are blocked.

**Vault recovery** shows a short-lived health reading. Perform recovery on the trusted operator host. Never enter unseal shares, private keys or Vault tokens on a phone. Website links open the corresponding signing tool in a separate Safari session. Check the website account independently.

## Check the workspace on a staging build

1. While signed out, open the guide. Search for a step, change the product type and filter by role. Confirm that operator actions remain unavailable.
2. Sign in as a builder. Confirm the handle, next step and activity counts on Overview. Open **My publishing** and compare the products with the same account on sign.modula.digital. A release ID for a different product must never replace your selected product.
3. With an eligible operator account, find a builder, filter inventory and review the grant history. Ensure that expired or revoked grants cannot be resumed. Switch accounts during confirmation and check that the old action cannot run.
4. Use **Security** with your own authenticator. Review a staging candidate with an independent approver. Check that the release digest matches on both devices, and that a grant suspension prevents the next signing action.
5. Sign out from the workspace. Reopen Developer Studio and confirm that the previous user's tools and data are gone.

## Local verification

From the repository root, run each command separately.

```sh
npm ci
npm run verify:boundary
npm run verify:design
npm run typecheck
npm test
```

On the Mac build host, wait for any active Xcode build to finish before starting another. Use the repository simulator script.

```sh
pgrep -x xcodebuild
ios/scripts/build-for-testing.sh
```

In Xcode, run `ModulaTests/BuilderSigningTests` and `ModulaTests/StudioGitHubTests`. Exercise these flows on a staging account. Check the light and dark themes, large text, file selection, changing accounts during review, and refusal after a grant is suspended. Use a second account to verify an installed release. Opening the signing website must use the official origin without bearer tokens or file contents in the URL. No database migration is needed for this app change.
