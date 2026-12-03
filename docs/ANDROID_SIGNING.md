# Android release signing

Android only installs an update over an existing app if both are signed with the
same certificate. Every published APK must therefore be signed with one fixed
key.

Up to `v0.24.1`, release APKs were signed with a debug key that the CI runner
generated for each build (`v0.24.0` and `v0.24.1` carry different
certificates). See [Moving existing installs](#moving-existing-installs).

## One-time setup

Do this on your own machine. The keystore and its password must never be
committed, pasted into a chat or an issue, or otherwise shared.

### 1. Create the keystore

`keytool` ships with Android Studio. It asks for a password: generate a long one
in your password manager.

```bash
"/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool" -genkeypair -storetype PKCS12 -keystore ~/rumble-release.keystore -alias rumble -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Rumble"
```

The alias must be `rumble`. The `-dname` value is visible to anyone who inspects
the APK.

**Back up the keystore file and the password** (for example both in your password
manager). GitHub secrets cannot be read back. If the key is lost, every user has
to uninstall and reinstall again.

### 2. Add the GitHub secrets

```bash
base64 -i ~/rumble-release.keystore | gh secret set ANDROID_KEYSTORE_BASE64 --repo GDur/rumble-voip
```

The next command prompts for the keystore password:

```bash
gh secret set ANDROID_KEYSTORE_PASSWORD --repo GDur/rumble-voip
```

### 3. Pin the certificate fingerprint

The fingerprint is public, so it is a repository *variable*, not a secret. CI
refuses to publish an APK signed with any other certificate. Export the
certificate (this asks for the keystore password once more):

```bash
"/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool" -exportcert -keystore ~/rumble-release.keystore -alias rumble -file ~/rumble-release.cer
```

Store its SHA-256:

```bash
shasum -a 256 ~/rumble-release.cer | awk '{print $1}' | gh variable set ANDROID_CERT_SHA256 --repo GDur/rumble-voip
```

Check that it shows 64 hexadecimal characters:

```bash
gh variable get ANDROID_CERT_SHA256 --repo GDur/rumble-voip
```

Until both secrets and the variable are set, the Android build workflow fails on
purpose, so a release made before then gets no APK.

## Checking that two builds match

The workflow prints the certificate fingerprint in the run summary. To compare
APKs yourself:

```bash
scripts/check-apk-cert.sh first/rumble-android.apk second/rumble-android.apk
```

It prints one fingerprint per APK and exits with an error if they differ.

To try it without making a release, run the workflow twice on a branch that
contains this setup (only tag builds are attached to a release):

```bash
gh workflow run android-build.yml --repo GDur/rumble-voip --ref <branch>
```

Then download each run's APK into its own folder:

```bash
gh run download <run-id> --repo GDur/rumble-voip --name rumble-android-apk --dir first
```

## Building locally

No setup is needed: without a release key, release builds are signed with your
debug key. Such an APK cannot update a published install, so do not distribute
it.

To sign local builds with the release key, create `android/key.properties`
(gitignored):

```properties
storeFile=/absolute/path/to/rumble-release.keystore
storePassword=...
keyAlias=rumble
keyPassword=...
```

`~` is not expanded, and `keyPassword` is the same as `storePassword`. The
environment variables `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`,
`ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD` override the file.

## Moving existing installs

The first APK signed with the new key cannot be installed over any earlier one.
Each user has to uninstall Rumble once and install it again. Later updates then
install normally.

The Android app has no in-app updater, so say this in the release notes. Until
that release is out, do not ask anyone to reinstall `v0.24.1` to get it: it is
signed with a throwaway key too, so they would have to reinstall twice.

Uninstalling **deletes the app's data**, including the server list and the
identity certificates. A server that knows a user by certificate will not
recognise them without it. Tell users, before they uninstall:

1. In Settings → Certificates, export every certificate and keep the files
   outside the app. They are saved without a password and contain the private
   key, so treat them as secrets.
2. Note down the saved servers (address, port, user name).
3. Uninstall Rumble, install the new APK, import the certificates (leave the
   password empty) and add the servers again. Then delete the exported files, or
   store them somewhere safe.

Before announcing this, try the export and import once on a real phone.
