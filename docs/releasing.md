# Releasing

Pushing a tag such as `v0.1.0` runs `.github/workflows/release.yml`. It tests, builds a universal app, signs and
notarizes it, publishes a GitHub release with the zip, and updates the cask in `dex157/homebrew-tap`.

```bash
git tag v0.1.0
git push origin v0.1.0
```

## One-time setup

### 1. Apple

You need an [Apple Developer Program](https://developer.apple.com/programs/enroll/) membership.

1. Certificate: in Xcode, open Settings → Accounts → Manage Certificates and add a **Developer ID Application**
   certificate. Export it from Keychain Access, together with its private key, as a password-protected `.p12`.
2. Notarization key: in App Store Connect, open Users and Access → Integrations → Team Keys and generate a key with
   the Developer role. Download the `.p8` and note the Key ID and the Issuer ID.

Keep both files in a safe place outside the repository. If the certificate leaks, it has to be revoked, and apps
already signed with it stop launching.

### 2. Homebrew tap

Create the public repository `dex157/homebrew-tap` with an initial commit, then give the workflow write access to that
repository only:

```bash
ssh-keygen -t ed25519 -N "" -C "aerostrip release" -f tap-key
gh repo deploy-key add tap-key.pub --repo dex157/homebrew-tap --title "aerostrip release" --allow-write
gh secret set TAP_DEPLOY_KEY --repo dex157/aerostrip --env release < tap-key
rm tap-key tap-key.pub
```

### 3. GitHub environment

Do this before you add any secret, including `TAP_DEPLOY_KEY`. In the repository settings, create an environment
named `release`. Under "Deployment branches and tags", choose the selected option and add the tag rule `v*`.

Add these as secrets of the environment, not of the repository:

| Secret | Value |
|---|---|
| `DEVELOPER_ID_P12` | The `.p12` file in base64: `base64 -i certificate.p12` |
| `DEVELOPER_ID_P12_PASSWORD` | Its password |
| `NOTARY_KEY` | Contents of the `.p8` file |
| `NOTARY_KEY_ID` | Key ID |
| `NOTARY_ISSUER_ID` | Issuer ID |
| `TAP_DEPLOY_KEY` | Private deploy key from step 2 |

## With the first release

Replace the "Install" section of `README.md` with:

```bash
brew install --cask dex157/tap/aerostrip
```

and a link to the Releases page. Keep the source build as an alternative.

## If a release fails

If it failed before "Publish the GitHub release", fix the cause and re-run the job, or delete the tag and push it
again. If only the tap update failed, do not re-run the job, because the release already exists. Render the cask from
the published zip and commit it to the tap yourself:

```bash
scripts/render-cask.sh 0.1.0 AeroStrip-v0.1.0.zip > ../homebrew-tap/Casks/aerostrip.rb
```
