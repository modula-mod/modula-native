# Sign and publish on iPhone

From **Product Hub**, open the menu and choose **Developer Studio → Sign and publish**. If you are editing a local project, return to the project list first. Check the handle at the top. Your local draft stays on your phone until you explicitly send product details.

## Try a package without publishing

1. Save a generator-built MPS 1.1 React Native archive to Files. Open **Packages → Choose package**. Select the original `.modula` or `.tgz` file, up to 50 MiB.
2. Check the version, package digest, bundle-set digest and three platform sizes. This reads the archive locally without running it. It does not prove a trusted publisher or an installed release.
3. For an existing GitHub release, use **Check provenance and device**. Select both the original `.tgz` and `.provenance.json` in one picker. Check the commit, tag and SHA-256. No account data or files are sent by this comparison.
4. To compare with the registry, choose the platform and enter the installed Modula version. **Check package plan** sends the product ID, versions and platform. Check the required packages and storage. Private drafts have no public plan.
5. For a release you have already installed, **Download installed packages → Verify and save to Files** retrieves the exact package through GreenField. You need an enabled, eligible installation and approved permissions. A revoked release, changed descriptor or digest mismatch stops export.

## Join and prepare a product

1. Open **Builder Programme**, save a developer profile and choose **Submit enrolment**. Refresh after an operator approves it.
2. Under **Security**, use your own authenticator. Save recovery codes in a safe place before leaving the setup sheet. Use **Confirm identity** before a sensitive operation. Keep passwords and codes out of support messages, evidence and audit reasons.
3. Check your publishers, organisations and verified namespace. You can register a publisher and submit a namespace claim. Publisher ownership, programme membership and signing grants are separate.
4. Choose **Add a product or import a manifest**. Import `modula.product.json`, a product list or an inspected package. Imports create private drafts only after you confirm. For an existing product, select it from **My products**. Creating a second product with the same ID will fail.
5. In **Product setup**, connect the GitHub repository and the branch. Commit the displayed proof as `.well-known/modula-signing-source.json` on that branch. Ask another operator to verify the source. Refresh, request activation with a reason and wait for approval.
6. For a transfer, name the recipient by account ID. They accept the request ID under **Builder Programme**. An operator decides the request. Reverify the repository and request reactivation before starting a new release.
7. For private testing, issue a time-limited invitation under **Install codes**. Save the single-use display securely. A tester redeems the code with the product ID. You can review usage and revoke a code. A code cannot authorize a signature.

## Request a server signature

1. Use a supported, active public product with a verified GitHub source and a current standard publisher grant. A local package or a private RN draft cannot be submitted directly to Vault.
2. Attach the unchanged package and provenance to a published GitHub release. Select the exact tag with **Start review**. Choose **Validate package** when available and refresh the status. You can also find a job by ID. Cancel and resume are available only in the states permitted by GreenField.
3. Give the job ID to an eligible release approver. They open **Release approval**, check the exact package, commit, permissions, candidate digest and evidence reference, then confirm. The builder cannot approve their own release. Changing the account or leaving the foreground clears the decision.
4. Refresh the product. Review the digest, commit and requested permissions. Select **Request online signing**, then confirm. The runner uses Vault. The app receives no private key. Wait for verification and refresh again.
5. Check the verification receipt and publisher grant. Choose **Publish to Product Hub** only when GreenField permits it. Confirm the public release and refresh until the job says **Published**. Check availability from another eligible account and install the exact version in Product Hub.

## Operator tools

The operator menu follows the signing website's handle hints. GreenField checks your authenticated account and permissions on every request. Use **Accounts** for exact-handle lookup and profile creation, **Builder governance** for membership, publisher access, namespace, repository and product decisions, and **Signing grants** for bounded grants and their history. Check the subject and publisher before confirming. Renewals use a fresh issuance when eligible. Self-grants are blocked.

**Vault recovery** shows a short-lived health reading. Perform recovery on the trusted operator host. Never enter unseal shares, private keys or Vault tokens on a phone. Website links open the corresponding signing tool in a separate Safari session. Check the website account independently.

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

In Xcode, run `ModulaTests/BuilderSigningTests` and exercise these flows on a staging account. Check the light and dark themes, large text, file selection, changing accounts during review, and refusal after a grant is suspended. Use a second account to verify an installed release. Opening the signing website must use the official origin without bearer tokens or file contents in the URL. No database migration is needed for this app change.
