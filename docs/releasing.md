# Releasing

Pushing a tag such as `v0.1.0` runs `.github/workflows/release.yml`. It tests, builds a universal app, signs it, publishes
a GitHub release with the zip, and updates the cask in `dex157/homebrew-tap`.

```bash
git tag v0.1.0
git push origin v0.1.0
```

## One-time setup

### 1. Certificate

AeroStrip is signed the way AeroSpace is: with a self-signed certificate and without notarization, so it needs no Apple
Developer Program membership. macOS ties the permissions of the app to the certificate, and they survive an update.

```bash
scripts/make-certificate.sh signing/certificate.p12
```

This adds `aerostrip-codesign-certificate` to your login keychain, where `scripts/build-app.sh` finds it, and writes the
`.p12` file for GitHub. The password of the file is in the keychain under the same name:

```bash
security find-generic-password -s aerostrip-codesign-certificate -w
```

Git ignores `signing`, and `git clean -x` deletes it, so keep a copy of the file and its password in another safe place. With a
new certificate every user has to
give the permissions again. With a stolen one somebody else's app can use the permissions given to AeroStrip.

macOS does not open such an app after a browser has downloaded it. The cask removes the quarantine mark that causes this.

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
| `CODESIGN_P12` | The `.p12` file in base64 |
| `CODESIGN_P12_PASSWORD` | Its password |
| `TAP_DEPLOY_KEY` | Private deploy key from step 2 |

```bash
base64 -i signing/certificate.p12 | gh secret set CODESIGN_P12 --repo dex157/aerostrip --env release
security find-generic-password -s aerostrip-codesign-certificate -w | tr -d '\n' |
    gh secret set CODESIGN_P12_PASSWORD --repo dex157/aerostrip --env release
```

## With the first release

Replace the "Install" section of `README.md` with:

```bash
brew install --cask dex157/tap/aerostrip
```

and a link to the Releases page. Say there that a zip from that page needs
`xattr -d com.apple.quarantine /Applications/AeroStrip.app`. Keep the source build as an alternative.

## If a release fails

If it failed before "Publish the GitHub release", fix the cause and re-run the job, or delete the tag and push it
again. If only the tap update failed, do not re-run the job, because the release already exists. Render the cask from
the published zip and commit it to the tap yourself:

```bash
scripts/render-cask.sh 0.1.0 AeroStrip-v0.1.0.zip > ../homebrew-tap/Casks/aerostrip.rb
```
