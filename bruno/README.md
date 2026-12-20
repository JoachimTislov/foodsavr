# Bruno collections

Hand-run API requests for the services FoodSavr talks to. Open a collection folder in [Bruno](https://www.usebruno.com/) (`Open Collection`), pick an environment, and send requests. Collections are plain-text `.bru` files.

| Collection | What it covers | Environments |
|---|---|---|
| [foodsavr-firebase](foodsavr-firebase/) | Firebase Auth, Firestore (REST, rules enforced) and App Check | `emulator`, `test`, `production` |
| [open-food-facts](open-food-facts/) | Barcode lookup and product search the app uses | `production`, `staging` |
| [grocery-stores](grocery-stores/) | Kassal.app, Matvaretabellen, Oda search, and the private Rema 1000, Coop and Trumf APIs | `default` |

## Secrets

Each collection reads its configuration from `process.env`. Copy the collection's `.env.example` to `.env` (gitignored) in the same folder and fill it in. Nothing secret is committed.

`grocery-stores` takes the public client configuration (endpoints, OAuth client IDs, Rema subscription key) from the `APP_ENV` repository variable. Start from it, then add your per-user tokens:

```sh
gh variable get APP_ENV > bruno/grocery-stores/.env
```

## foodsavr-firebase

1. **Emulator**: run `make start-firebase-emulators` (Auth 4337, Firestore 8737), select `emulator`, run `Auth / Sign in with password` (the seeded user is `bob@example.com`).
2. **Test project**: register an App Check debug token in the Firebase Console, put it and the project values in `.env`, select `test`, then run `App Check / Exchange debug token` followed by `Auth / Sign in with password`. The App Check token lasts about an hour; a 403 means run the exchange again.
3. **Production**: the debug token is never used against production (see `lib/main.dart`). Paste a short-lived App Check token in `.env` if you must call it by hand.

Firestore requests run as the signed-in user, so `firestore.rules` applies. The write pair `Create shopping entry` and `Delete shopping entry` is the only mutation.

## grocery-stores

Kassal.app needs a token from your profile at kassal.app. Rema 1000, Coop and Trumf are reverse-engineered private APIs: use your own account and tokens only, and read [the legal and risk notes](../doc/research/private-api-legal-and-risk.md) first. Their endpoints and response shapes are documented in [doc/integrations/no/](../doc/integrations/no/README.md) and may change without notice. Each chain folder has `Refresh access token`, which exchanges your refresh token at the chain's token endpoint (from `APP_ENV`); the interactive login itself stays in the app.

## Command line

```sh
cd bruno/open-food-facts
npx @usebruno/cli run products --env production
```
