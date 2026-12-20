# Bruno collections

Hand-run API requests for the services FoodSavr talks to. Open a collection folder in [Bruno](https://www.usebruno.com/) (`Open Collection`), pick an environment, and send requests. Collections are plain-text `.bru` files.

| Collection | What it covers | Environments |
|---|---|---|
| [foodsavr-firebase](foodsavr-firebase/) | Firebase Auth, Firestore (REST, rules enforced) and App Check | `emulator`, `test`, `production` |
| [open-food-facts](open-food-facts/) | Barcode lookup and product search the app uses | `production`, `staging` |
| [grocery-stores](grocery-stores/) | Kassal.app, Matvaretabellen, Oda search, and the private Rema 1000, Coop and Trumf APIs | `default` |

## Secrets

Per-user values are read from `process.env`. Copy the collection's `.env.example` to `.env` (gitignored) in the same folder and fill it in. Nothing secret is committed.

Public client configuration is different: `grocery-stores` commits its endpoints, OAuth client IDs and the Rema subscription key in `environments/default.bru`, copied from the `APP_ENV` repository variable. Those values ship inside the store apps and the secrets registry marks them `public = true`, so the collection runs without a `.env` for everything except your own tokens. To see the source of truth:

```sh
gh variable get APP_ENV
```

## foodsavr-firebase

1. **Emulator**: run `make start-firebase-emulators` (Auth 4337, Firestore 8737), select `emulator`, run `Auth / Sign in with password` (the seeded user is `bob@example.com`).
2. **Test project**: mint an App Check debug token from the CLI instead of the console, then put it and the project values in `.env`, select `test`, and run `App Check / Exchange debug token` followed by `Auth / Sign in with password`. The App Check token lasts about an hour; a 403 means run the exchange again.

   ```sh
   firebase appcheck:debugtokens:create --project foodsavr-test \
     --app 1:965790789072:web:95b2627567ba28b9ae1dd5 --display-name bruno-test
   ```

   The `--app` flag is required: the test project has both an Android and a web app, and the web app is the one whose key and id the exchange request works with. The command registers the token and prints the UUID to copy into `FIREBASE_TEST_APP_CHECK_DEBUG_TOKEN`. It also saves the token to `~/.config/configstore/firebase-appcheck.json` so local Firebase SDKs pick it up; pass `--no-save-local` to skip that. `firebase appcheck:debugtokens:list` shows registered tokens and `firebase appcheck:debugtokens:delete <id>` removes one.
3. **Production**: the debug token is never used against production (see `lib/main.dart`). Paste a short-lived App Check token in `.env` if you must call it by hand.

Firestore requests run as the signed-in user, so `firestore.rules` applies. The write pair `Create shopping entry` and `Delete shopping entry` is the only mutation.

## grocery-stores

Kassal.app needs a token from your profile at kassal.app. Rema 1000, Coop and Trumf are reverse-engineered private APIs: use your own account and tokens only, and read [the legal and risk notes](../doc/research/private-api-legal-and-risk.md) first. Their endpoints and response shapes are documented in [doc/integrations/no/](../doc/integrations/no/README.md) and may change without notice. Each chain folder has `Refresh access token`, which exchanges your refresh token at the chain's token endpoint; the interactive login itself stays in the app.

## Command line

```sh
cd bruno/open-food-facts
npx @usebruno/cli run products --env production
```
