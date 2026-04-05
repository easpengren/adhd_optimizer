# Gemini voice habits + Google Tasks “live bridge”

Use the **Gemini app / Gemini Live** on your phone to capture tasks by voice. Items land in **Google Tasks**; **Gǎishàn** (this Flutter app) reads them via the API after **Refresh** or every **30 seconds** while the app is open and in the foreground.

## Phrasing that keeps lists tidy

Google routes tasks to lists by name. Repeat the **same list names** you use in the Google Tasks app so voice adds go to the right “bucket” (Horizon-style containers).

| Intent | Example phrase |
|--------|------------------|
| Default / day-to-day | “Add *buy strings* to **My Tasks**.” |
| Music / Whip Sigils | “Add *book rehearsal* to my **Whip Sigils** list.” |
| Work | “Add *SEIU workflow review* to my **Work** list.” |
| Car / errands | “Add *order sway bar links* to my **Audi** list.” |

Tip: Create empty lists in **Google Tasks** (web or app) first—e.g. **Whip Sigils**, **Work**, **Audi**—so Gemini and your assistant can target them reliably.

## OAuth setup (Android, one-time)

This app does **not** ship `google-services.json`. The [`google_sign_in_android`](https://pub.dev/packages/google_sign_in_android#integration) plugin requires:

1. A **Web application** OAuth 2.0 client ID (used as `serverClientId` in code).
2. An **Android** OAuth client with your **package name** + **SHA-1**.

### Steps

1. In [Google Cloud Console](https://console.cloud.google.com/), pick a project and enable **Google Tasks API** and **Google Calendar API** (same project as your OAuth clients).
2. Configure the **OAuth consent screen** (add your Google account as a test user while in Testing mode). Under **Scopes**, include `https://www.googleapis.com/auth/tasks` so the app can **create** tasks (not only read). After upgrading from read-only, **sign out and sign in again** in the app so Google asks for the new permission.
3. **Credentials → Create credentials → OAuth client ID → Web application.**  
   Copy the client ID (ends with `.apps.googleusercontent.com`).
4. **Create credentials → OAuth client ID → Android**:
   - **Package name**: `com.adhd.optimizer.adhd_optimizer`
   - **SHA-1** (debug):  
     `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android`
5. Put the **Web** client ID where the app can read it (pick one):

   **A — Recommended:** edit  
   `android/app/src/main/res/values/strings.xml`  
   and replace `REPLACE_WITH_WEB_CLIENT_ID` in `default_web_client_id` with your full Web client ID, then:

   ```bash
   flutter run
   ```

   **B — Alternative:** pass at run time (IDE “Run” often omits this unless configured):

   ```bash
   flutter run --dart-define=GOOGLE_SERVER_CLIENT_ID=YOUR_WEB_CLIENT_ID.apps.googleusercontent.com
   ```

The Android plugin uses **either** Dart `initialize(serverClientId: …)` **or** `strings.xml` when the Dart value is omitted.

### If sign-in still fails

- **Error code 10 / `clientConfigurationError`:** wrong package name or SHA-1 on the Android client, or wrong `GOOGLE_SERVER_CLIENT_ID`.
- **“Canceled” right after picking an account:** often the same misconfiguration; double-check SHA-1 for the build you run (debug vs release keystore).
