# BizAble app

The Flutter app (Android and iOS; the web build is for local testing). It
talks to the backend in [`../backend`](../backend/README.md); the API is
described in [`BACKEND_API.md`](../BACKEND_API.md).

## Run against a local backend

Start the backend first (see its README); it listens on port 8000.

```powershell
flutter run
```

The app finds the backend at `http://10.0.2.2:8000` on the Android
emulator and `http://localhost:8000` everywhere else. On a real phone, or
for a deployed server, pass the address:

```powershell
flutter run --dart-define=API_BASE_URL=http://192.168.1.20:8000
```

```powershell
flutter build apk --dart-define=API_BASE_URL=https://bizable-api.onrender.com
```

### Signing in

- **Google**: on Android and iOS. The backend's `GOOGLE_CLIENT_IDS` must
  include the Web client ID in `lib/data/api/api_config.dart`. Android also
  needs the debug or release SHA-1 registered on the Android OAuth client.
- **Guest**: no account; the server makes a sample business for this
  install. Invoices and dealer bills need Google; a guest can switch to
  Google from Profile and keep their data.
- **Developer sign-in**: for a backend with `ALLOW_DEV_LOGIN=true`, add
  `--dart-define=DEV_LOGIN=true` to a debug or profile build. It never
  shows in a release build.

To try it in a browser without a phone:

```powershell
flutter run -d chrome --dart-define=DEV_LOGIN=true
```

The backend accepts browser calls from `localhost` only while
`ALLOW_DEV_LOGIN=true`. Google sign-in is not offered in the browser.

### Without a server

`--dart-define=DEMO=true` runs on built-in sample data, with no sign-in,
invoices or bills. The widget tests use the same data.

## Push notifications

Firebase Cloud Messaging tells the shop about new bills and paid invoices.
It needs the Firebase config files, which are not in git:

- `android/app/google-services.json`
- `ios/Runner/GoogleService-Info.plist`

Without them the app still builds and runs, with push off.

## Payments

Paying a dealer's bill opens eSewa: the eSewa app (Intent) on a phone, the
eSewa website (ePay) elsewhere. The app then waits for the backend to
confirm the payment. While the backend runs with `ESEWA_MODE=standin`,
"eSewa" is the backend's own stand-in; sign in there with eSewa's published
test login.

## Checks

```powershell
flutter analyze
```

```powershell
flutter test
```
