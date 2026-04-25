# CampVibe Wallet And Licensing Backend

This service now does three jobs:

- generates and signs real Apple Wallet `.pkpass` files for CampVibe member IDs
- serves campground licensing and billing metadata so CampVibe can lock access unless a campground has an active subscription or license
- accepts secured campground purchase provisioning requests from your website and creates the first campground admin account
- sends password reset emails for campground-based app sign-in using the configured SMTP server directly
- registers device tokens and sends APNs emergency push alerts to selected campground audiences

It is intentionally small:
- no framework dependency is required
- signing is done with `openssl`
- bundling is done with the system `zip` command
- member records can come from `members.sample.json` or from query parameters
- campground license records can come from `campgrounds.sample.json`
- provisioned admin accounts are stored in `admin-accounts.sample.json`
- device registrations are stored in `device-registrations.sample.json`

## What this backend does

- Serves `GET /passes/:campCode/:memberNumber.pkpass`
- Serves campground licensing endpoints for app gating
- Generates `pass.json`
- Builds `manifest.json`
- Signs the manifest with your Apple Wallet pass certificate
- Returns a valid signed `.pkpass`

## What you still need from Apple

Before this can sign production passes, you need:

1. A Wallet Pass Type ID
2. A pass-signing certificate for that Pass Type ID
3. The Apple WWDR certificate in PEM format
4. The private key for your pass-signing certificate in PEM format

## Quick start

1. Copy `.env.example` to `.env`
2. Fill in your Apple identifiers and certificate paths
3. Make sure `openssl` and `zip` are available on the machine
4. Start the server:

```bash
cd "/Users/jbounds/Library/Mobile Documents/com~apple~CloudDocs/Xcode/CampVibe/wallet-backend"
set -a
source .env
set +a
npm start
```

The server listens on `http://localhost:8080` by default.

For a public deployment, set:

- `PUBLIC_BASE_URL=https://6js.fa4.myftpupload.com/campvibe-api`

That makes the canonical public provisioning handoff URL:

```text
https://6js.fa4.myftpupload.com/campvibe-api/provisioning/purchase
```

And the password reset email endpoint:

```text
https://6js.fa4.myftpupload.com/campvibe-api/auth/forgot-password
```

For password reset email delivery, also configure:

- `SMTP_HOST`
- `SMTP_PORT`
- `SMTP_USER`
- `SMTP_PASSWORD`
- `SMTP_FROM`
- `SMTP_SECURE`

For backend-driven push alerts, also configure:

- `DEVICE_REGISTRATION_DATA_PATH`
- `EMERGENCY_PUSH_SIGNING_SECRET`
- `EMERGENCY_SENDER_TOKEN_SECRET`
- `EMERGENCY_SENDER_TOKEN_LIFETIME_SECONDS`
- `EMERGENCY_CHALLENGE_LIFETIME_SECONDS`
- `APNS_KEY_ID`
- `APNS_TEAM_ID`
- `APNS_BUNDLE_ID`
- `APNS_PRIVATE_KEY_PATH`
- `APNS_USE_SANDBOX`

## Member data

The backend reads member records from `members.sample.json` by default. Point `MEMBER_DATA_PATH` at your real member export when you are ready.

Example record:

```json
{
  "campCode": "WILLOW123",
  "memberNumber": "WILLOW123-431982",
  "name": "Josh Admin",
  "campgroundName": "Willow Creek Campground",
  "siteNumber": "123",
  "badge": "Over 21",
  "emailAddress": "josh@willowcreekcamp.com"
}
```

## Endpoint

### `GET /passes/:campCode/:memberNumber.pkpass`

This returns a signed Apple Wallet pass.

The backend will first try to look up the member in the member data file. You can also override fields at request time with query params:

- `name`
- `campgroundName`
- `siteNumber`
- `badge`
- `email`

Example:

```text
http://localhost:8080/passes/WILLOW123/WILLOW123-431982.pkpass?name=Josh%20Admin&campgroundName=Willow%20Creek%20Campground&siteNumber=123&badge=Over%2021
```

## Campground licensing

Campground organizations should pay you, not individual campers. This backend now supports a simple organization-level license model that works for both:

- public campgrounds
- private members-only campgrounds

The sample license records live in `campgrounds.sample.json`.

Example campground record:

```json
{
  "campCode": "WILLOW123",
  "name": "Willow Creek Campground",
  "campgroundType": "private-members-only",
  "license": {
    "status": "active",
    "tier": "Growth",
    "interval": "Annual",
    "renewalDate": "2027-01-10",
    "seatLimit": 400,
    "billingPortalURL": "https://billing.campvibe.app/portal/WILLOW123"
  }
}
```

Supported license statuses:

- `active`
- `trial`
- `pastDue`
- `suspended`
- `canceled`

CampVibe should only grant full access when a campground is `active` or `trial`.

### `GET /campgrounds`

Returns the campground license records the app can use to sync organization status.

### `GET /campgrounds/:campCode/license`

Returns the license payload for one campground.

Example:

```text
http://localhost:8080/campgrounds/WILLOW123/license
```

### `GET /billing/checkout-link?campCode=WILLOW123&tier=Growth&interval=Annual`

Returns a billing checkout URL for starting a new subscription or renewal flow.

### `GET /billing/portal-link?campCode=WILLOW123`

Returns the billing portal URL for a campground account.

By default these URLs are built from:

- `BILLING_CHECKOUT_BASE_URL`
- `BILLING_PORTAL_BASE_URL`

You can later point those at a real Stripe-backed billing site or customer portal.

## Password reset email delivery

### `POST /auth/forgot-password`

This endpoint sends the CampVibe password reset email from your configured SMTP account.

Request body:

```json
{
  "campgroundCode": "WILLOW123",
  "email": "josh@example.com",
  "newPassword": "generated-password"
}
```

The email uses:

- subject: `Password Reset`
- body: `Please see use your new password {newPassword}. If you did not request a password reset please request a new password reset and change your password now.`

The backend includes a small in-memory rate limit on this endpoint to reduce abuse.

## Device registration and emergency push alerts

CampVibe can now register APNs device tokens with the backend and send real emergency push notifications even when the app is not running.

### `POST /devices/register`

Registers or updates one iOS device for a campground account.

Request body:

```json
{
  "campgroundCode": "WILLOW123",
  "email": "josh@campvibe.app",
  "camperName": "Josh Admin",
  "roleNames": ["Admin Camper"],
  "deviceToken": "hex-apns-device-token",
  "pushEnabled": true,
  "platform": "ios",
  "appBundleID": "app.CampVibe.CampVibe"
}
```

### `POST /devices/unregister`

Removes one registered device token for a campground account.

Request body:

```json
{
  "campgroundCode": "WILLOW123",
  "email": "josh@campvibe.app",
  "deviceToken": "hex-apns-device-token"
}
```

### `POST /security/challenge`

Issues a short-lived one-time challenge for an authorized emergency sender.

Bootstrap protection:

- the app sends `X-CampVibe-Timestamp`
- the app sends `X-CampVibe-Signature`
- the backend verifies an HMAC-SHA256 signature using `EMERGENCY_PUSH_SIGNING_SECRET`

Request body:

```json
{
  "campgroundCode": "WILLOW123",
  "senderEmail": "josh@campvibe.app",
  "senderName": "Josh Admin",
  "senderRoleNames": ["Admin Camper"],
  "deviceToken": "hex-apns-device-token"
}
```

### `POST /auth/emergency-sender-token`

Exchanges the one-time challenge plus Apple device trust evidence for a short-lived emergency sender bearer token.

Bootstrap protection:

- the app sends `X-CampVibe-Timestamp`
- the app sends `X-CampVibe-Signature`
- the backend verifies an HMAC-SHA256 signature using `EMERGENCY_PUSH_SIGNING_SECRET`

Request body:

```json
{
  "campgroundCode": "WILLOW123",
  "senderEmail": "josh@campvibe.app",
  "senderName": "Josh Admin",
  "senderRoleNames": ["Admin Camper"],
  "deviceToken": "hex-apns-device-token",
  "challengeID": "uuid",
  "deviceTrust": {
    "provider": "appAttest",
    "challenge": "base64-challenge",
    "keyID": "app-attest-key-id",
    "attestationObject": "base64-attestation",
    "assertion": "base64-assertion"
  }
}
```

The app can also fall back to:

```json
{
  "deviceTrust": {
    "provider": "deviceCheck",
    "challenge": "base64-challenge",
    "deviceCheckToken": "base64-devicecheck-token"
  }
}
```

### `POST /notifications/emergency`

Sends an APNs alert to all registered devices in the selected campground audience.

This route now requires a short-lived bearer token from `/auth/emergency-sender-token`, and the backend still checks that the sender device remains registered for the campground with an allowed role.

Request body:

```json
{
  "campgroundCode": "WILLOW123",
  "title": "Emergency Alert",
  "body": "Please shelter in place immediately.",
  "audience": "Everyone"
}
```

Supported audience names:

- `Everyone`
- `All Campers`
- `Day Passers`
- `Extended Day Passers`
- `Multi Passers`
- `Nightly Campers`
- `Seasonal Campers`
- `Moderators`
- `Park Rangers`
- `Staff`
- `Admins`
- `Campground Management`

The route returns the attempted device count, sent count, and any failed APNs tokens.

Important note:

- this backend now requires both short-lived sender tokens and Apple device trust evidence in the emergency-send flow
- the current implementation structurally validates App Attest / DeviceCheck evidence and binds it to a one-time challenge
- it does not yet perform full Apple server-side attestation verification against Apple’s services or certificate chain, so treat this as a strong hardening step rather than the final production attestation layer

## Website provisioning

Your site at [6js.fa4.myftpupload.com](https://6js.fa4.myftpupload.com) can now call the backend after a license purchase completes.

### `POST /provisioning/purchase`

Canonical public URL:

```text
https://6js.fa4.myftpupload.com/campvibe-api/provisioning/purchase
```

This endpoint:

- accepts a secured purchase payload
- creates the campground record
- stores the license key on the campground
- creates the first campground admin member record
- creates a backend admin account with a one-time temporary password

The backend now supports CORS for the configured website origin through:

- `ALLOWED_ORIGINS`
- `PUBLIC_BASE_URL`

It also requires:

- `PROVISIONING_SHARED_SECRET`

The request must send this header:

- `X-CampVibe-Provisioning-Secret`

Example request:

```json
{
  "campgroundName": "Blue Heron Campground",
  "campgroundAddress": "100 River Road, Mason, MI 48854",
  "campgroundType": "private-members-only",
  "licenseKey": "S-BLUEHERON-2026",
  "authorizedName": "Avery Owner",
  "authorizedTitle": "Campground Owner",
  "authorizedEmail": "avery@blueheroncamp.com",
  "authorizedPhone": "555-100-2000",
  "annualPrice": "1499",
  "setupFee": "299",
  "notes": "Purchased from website checkout"
}
```

If the license key starts with `C`, include `customSiteLimit` in the JSON body.

Example response:

```json
{
  "ok": true,
  "provisioned": {
    "campCode": "BLUEHE100",
    "memberNumber": "BLUEHE100-ADMIN-431982",
    "licenseKey": "S-BLUEHERON-2026",
    "campgroundName": "Blue Heron Campground",
    "authorizedAdmin": {
      "name": "Avery Owner",
      "email": "avery@blueheroncamp.com"
    },
    "adminAccount": {
      "emailAddress": "avery@blueheroncamp.com",
      "role": "campgroundAdmin",
      "memberNumber": "BLUEHE100-ADMIN-431982",
      "temporaryPassword": "generated-once",
      "passwordResetRequired": true
    }
  }
}
```

Important:

- the backend stores only the password hash, so capture or deliver the returned `temporaryPassword` immediately
- for best security, call this provisioning endpoint from your website backend after payment succeeds, not directly from public browser code

### `POST /provisioning/purchase`

Creates a new campground record and an initial admin member record from a completed website checkout handoff.

Use the shared secret header:

- `X-CampVibe-Provisioning-Secret: <your secret>`

Example JSON body:

```json
{
  "campgroundName": "Blue Pine Campground",
  "campgroundSize": "Medium campground (50-100 sites)",
  "campgroundAddress": "123 Forest Lane",
  "authorizedName": "Avery Manager",
  "authorizedTitle": "Owner",
  "authorizedEmail": "avery@example.com",
  "authorizedPhone": "555-0100",
  "licenseKey": "M-ABC123-DEF456-7890AB",
  "annualPrice": "$550/year",
  "setupFee": "$250 one-time setup",
  "notes": "Purchased from CampVibe website"
}
```

Response includes:

- generated `campCode`
- generated admin `memberNumber`
- echoed `licenseKey`

The endpoint writes to the configured campground and member JSON data files, so the backend becomes the source of truth for the new campground/license record.

## App integration

In CampVibe, set the campground Wallet pass URL template to something like:

```text
http://localhost:8080/passes/{campCode}/{memberNumber}.pkpass?name={name}&campgroundName={campgroundName}&siteNumber={siteNumber}&badge={badge}&email={email}
```

The app can now call the backend and present the native Apple Wallet add sheet.

For licensing, the app can also:

- fetch `GET /campgrounds/:campCode/license`
- gate access when status is `pastDue`, `suspended`, or `canceled`
- open the returned billing portal URL for staff/admin users

## Template assets

The `template/` folder contains the pass bundle images used at signing time.

Right now it is seeded with CampVibe artwork so the pass can build immediately. You can replace those files with final Wallet artwork at any time:

- `icon.png`
- `icon@2x.png`
- `logo.png`
- `logo@2x.png`

The backend also supports age badge artwork in the template folder. When a member has one of these badge values, the matching image is copied into the pass as `thumbnail.png` so it appears on the Wallet card:

- `Under 18` -> `Under 18.png`
- `Over Under` -> `Over Under.png`
- `Over 21` -> `Over 21.png`

## Health check

`GET /health`

Returns whether the key signing configuration is present and how many member, campground, and admin-account records were loaded.

## Public config discovery

`GET /public-config`

Returns the backend’s canonical public URLs, including the provisioning handoff URL your website should use.

## Important note about Wallet updates

This backend signs and serves real passes, but it does **not** yet implement the full Apple Wallet web service for remote pass updates and device registrations.

That means:
- adding a pass to Wallet works
- downloading a newly generated pass works
- automatic push-based Wallet updates for site changes are not implemented yet

If you want, the next step can be adding the Apple Wallet web service endpoints so member cards in Wallet can update automatically when site assignments change.
