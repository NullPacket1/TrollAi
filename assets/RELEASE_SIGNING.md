# Private Android release signing

The GitHub workflow can sign the APK and Android App Bundle with your own upload/release keystore. Keep that keystore and its passwords private. Do not commit the keystore or `key.properties` to GitHub.

## 1. Create a keystore locally

Run this on a computer with Java `keytool` installed:

```bash
keytool -genkeypair -v \
  -keystore trolai-upload.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias trolai-upload
```

Choose a strong keystore password and key password. Store them in a password manager and keep a secure offline backup of the `.jks` file. Losing the signing key can prevent you from publishing updates to the same Android application ID.

## 2. Encode the keystore as Base64

From the directory containing `trolai-upload.jks`, run:

```bash
python3 -c "import base64; print(base64.b64encode(open('trolai-upload.jks','rb').read()).decode())"
```

Copy the complete output privately. It is the value for the first GitHub secret below.

## 3. Add GitHub Actions secrets

Open your repository → **Settings → Secrets and variables → Actions → New repository secret**. Add these four secrets:

| Secret name | Value |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | Complete Base64 output from step 2 |
| `ANDROID_KEYSTORE_PASSWORD` | Keystore password |
| `ANDROID_KEY_ALIAS` | `trolai-upload` (or the alias you chose) |
| `ANDROID_KEY_PASSWORD` | Password for the key alias |

Do not put the values in source files, workflow YAML, issues, or chat messages.

## 4. Build

Push a commit or run **Actions → Build TroLAí APK → Run workflow**. When all four secrets exist, the workflow creates the temporary keystore file inside the runner and configures the release Gradle signing config. The keystore is not included in the uploaded artifact.

The artifact contains:

- `app-release.apk` for direct Android installation/testing.
- `app-release.aab` for a Google Play publishing workflow.
- SHA-256 checksum files.

If one or more secrets are missing, the workflow deliberately falls back to Flutter's default debug signing configuration. That output is for local testing only and is not suitable for Google Play publication or a durable release-update path.

## Important

- Keep the signing keystore and passwords backed up securely.
- Never rotate or replace the keystore casually after publishing; Android update signing must remain consistent (or use the official Play App Signing upload-key reset process where applicable).
- A green GitHub build verifies that the workflow completed; still install the APK and test provider connections, speech permission, attachments, database persistence, and backup restore on a real device.
