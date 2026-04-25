const http = require("http");
const https = require("https");
const tls = require("tls");
const fs = require("fs");
const fsp = require("fs/promises");
const path = require("path");
const os = require("os");
const crypto = require("crypto");
const { URL } = require("url");
const { spawn } = require("child_process");

loadDotEnv(path.join(__dirname, ".env"));

const config = {
  port: Number(process.env.PORT || 8080),
  host: process.env.HOST || "0.0.0.0",
  passTypeIdentifier: process.env.PASS_TYPE_IDENTIFIER || "",
  teamIdentifier: process.env.TEAM_IDENTIFIER || "",
  organizationName: process.env.ORGANIZATION_NAME || "CampVibe",
  passDescription: process.env.PASS_DESCRIPTION || "CampVibe Digital Member ID",
  wwdrCertificatePath: process.env.WWDR_CERT_PATH || "",
  signerCertificatePath: process.env.SIGNER_CERT_PATH || "",
  signerKeyPath: process.env.SIGNER_KEY_PATH || "",
  signerKeyPassphrase: process.env.SIGNER_KEY_PASSPHRASE || "",
  templateDir: process.env.PASS_TEMPLATE_DIR || path.join(__dirname, "template"),
  memberDataPath: process.env.MEMBER_DATA_PATH || path.join(__dirname, "members.sample.json"),
  campgroundDataPath: process.env.CAMPGROUND_DATA_PATH || path.join(__dirname, "campgrounds.sample.json"),
  adminAccountDataPath: process.env.ADMIN_ACCOUNT_DATA_PATH || path.join(__dirname, "admin-accounts.sample.json"),
  deviceRegistrationDataPath: process.env.DEVICE_REGISTRATION_DATA_PATH || path.join(__dirname, "device-registrations.sample.json"),
  provisioningSharedSecret: process.env.PROVISIONING_SHARED_SECRET || "",
  emergencyPushSigningSecret: process.env.EMERGENCY_PUSH_SIGNING_SECRET || "",
  emergencySenderTokenSecret: process.env.EMERGENCY_SENDER_TOKEN_SECRET || process.env.EMERGENCY_PUSH_SIGNING_SECRET || "",
  emergencySenderTokenLifetimeSeconds: Number(process.env.EMERGENCY_SENDER_TOKEN_LIFETIME_SECONDS || 300),
  emergencyChallengeLifetimeSeconds: Number(process.env.EMERGENCY_CHALLENGE_LIFETIME_SECONDS || 180),
  allowedOrigins: (process.env.ALLOWED_ORIGINS || "https://6js.fa4.myftpupload.com")
    .split(",")
    .map((origin) => origin.trim())
    .filter(Boolean),
  publicBaseURL: process.env.PUBLIC_BASE_URL || "https://6js.fa4.myftpupload.com/campvibe-api",
  billingCheckoutBaseURL: process.env.BILLING_CHECKOUT_BASE_URL || "https://billing.campvibe.app/checkout",
  billingPortalBaseURL: process.env.BILLING_PORTAL_BASE_URL || "https://billing.campvibe.app/portal",
  smtpHost: process.env.SMTP_HOST || "smtp.campvibe.app",
  smtpPort: Number(process.env.SMTP_PORT || 465),
  smtpUser: process.env.SMTP_USER || "noreply@campvibe.app",
  smtpPassword: process.env.SMTP_PASSWORD || "",
  smtpFrom: process.env.SMTP_FROM || "noreply@campvibe.app",
  smtpSecure: sanitizeField(process.env.SMTP_SECURE, "true").toLowerCase() !== "false",
  apnsKeyID: process.env.APNS_KEY_ID || "",
  apnsTeamID: process.env.APNS_TEAM_ID || process.env.TEAM_IDENTIFIER || "",
  apnsBundleID: process.env.APNS_BUNDLE_ID || "app.CampVibe.CampVibe",
  apnsPrivateKeyPath: process.env.APNS_PRIVATE_KEY_PATH || "",
  apnsUseSandbox: sanitizeField(process.env.APNS_USE_SANDBOX, "true").toLowerCase() !== "false",
  backgroundColor: process.env.PASS_BACKGROUND_COLOR || "rgb(28, 117, 88)",
  foregroundColor: process.env.PASS_FOREGROUND_COLOR || "rgb(255, 255, 255)",
  labelColor: process.env.PASS_LABEL_COLOR || "rgb(227, 244, 235)"
};

const requiredTemplateFiles = ["icon.png", "icon@2x.png", "logo.png", "logo@2x.png"];
const passwordResetRateLimitWindowMs = 15 * 60 * 1000;
const passwordResetMaxRequestsPerWindow = 5;
const passwordResetRequestLog = new Map();
const emergencyPushMaxClockSkewSeconds = 5 * 60;
const emergencySenderChallenges = new Map();
const badgeTemplateFiles = {
  "Under 18": "Under 18.png",
  "Over Under": "Over Under.png",
  "Over 21": "Over 21.png"
};

function sendJson(response, statusCode, payload, extraHeaders = {}) {
  response.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    ...extraHeaders
  });
  response.end(JSON.stringify(payload, null, 2));
}

function loadDotEnv(filePath) {
  if (!fs.existsSync(filePath)) {
    return;
  }

  const lines = fs.readFileSync(filePath, "utf8").split(/\r?\n/);
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) {
      continue;
    }
    const separatorIndex = trimmed.indexOf("=");
    if (separatorIndex === -1) {
      continue;
    }
    const key = trimmed.slice(0, separatorIndex).trim();
    let value = trimmed.slice(separatorIndex + 1).trim();
    value = value.replace(/^['"]|['"]$/g, "");
    if (!(key in process.env)) {
      process.env[key] = value;
    }
  }
}

function sanitizeField(value, fallback = "") {
  if (value === undefined || value === null) {
    return fallback;
  }
  return String(value).trim();
}

function slugLetters(value) {
  return sanitizeField(value)
    .toUpperCase()
    .replace(/[^A-Z0-9]+/g, "");
}

function escapeRegExp(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function parseMemberNumberFromSerial(serialNumber) {
  const lastDash = serialNumber.lastIndexOf("-");
  if (lastDash === -1) {
    return serialNumber;
  }
  return serialNumber.slice(lastDash + 1);
}

async function loadMembers() {
  try {
    const raw = await fsp.readFile(config.memberDataPath, "utf8");
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed.members) ? parsed.members : [];
  } catch (error) {
    if (error.code === "ENOENT") {
      return [];
    }
    throw error;
  }
}

async function findMember(campCode, memberNumber) {
  const members = await loadMembers();
  const normalizedCampCode = campCode.toLowerCase();
  const normalizedMemberNumber = memberNumber.toLowerCase();

  return members.find((member) => {
    const memberCampCode = sanitizeField(member.campCode).toLowerCase();
    const rawMemberNumber = sanitizeField(member.memberNumber);
    const extractedMemberNumber = parseMemberNumberFromSerial(rawMemberNumber);
    return memberCampCode === normalizedCampCode &&
      (rawMemberNumber.toLowerCase() === normalizedMemberNumber ||
       extractedMemberNumber.toLowerCase() === normalizedMemberNumber);
  });
}

async function loadCampgrounds() {
  try {
    const raw = await fsp.readFile(config.campgroundDataPath, "utf8");
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed.campgrounds) ? parsed.campgrounds : [];
  } catch (error) {
    if (error.code === "ENOENT") {
      return [];
    }
    throw error;
  }
}

async function saveCampgrounds(campgrounds) {
  await fsp.writeFile(
    config.campgroundDataPath,
    JSON.stringify({ campgrounds }, null, 2) + "\n",
    "utf8"
  );
}

async function saveMembers(members) {
  await fsp.writeFile(
    config.memberDataPath,
    JSON.stringify({ members }, null, 2) + "\n",
    "utf8"
  );
}

async function loadAdminAccounts() {
  try {
    const raw = await fsp.readFile(config.adminAccountDataPath, "utf8");
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed.adminAccounts) ? parsed.adminAccounts : [];
  } catch (error) {
    if (error.code === "ENOENT") {
      return [];
    }
    throw error;
  }
}

async function saveAdminAccounts(adminAccounts) {
  await fsp.writeFile(
    config.adminAccountDataPath,
    JSON.stringify({ adminAccounts }, null, 2) + "\n",
    "utf8"
  );
}

async function loadDeviceRegistrations() {
  try {
    const raw = await fsp.readFile(config.deviceRegistrationDataPath, "utf8");
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed.deviceRegistrations) ? parsed.deviceRegistrations : [];
  } catch (error) {
    if (error.code === "ENOENT") {
      return [];
    }
    throw error;
  }
}

async function saveDeviceRegistrations(deviceRegistrations) {
  await fsp.writeFile(
    config.deviceRegistrationDataPath,
    JSON.stringify({ deviceRegistrations }, null, 2) + "\n",
    "utf8"
  );
}

async function findCampground(campCode) {
  const campgrounds = await loadCampgrounds();
  const normalizedCampCode = sanitizeField(campCode).toLowerCase();
  return campgrounds.find((campground) => sanitizeField(campground.campCode).toLowerCase() === normalizedCampCode);
}

function campgroundLicensePayload(campground) {
  if (!campground) {
    return null;
  }

  const license = campground.license || {};
  return {
    campCode: sanitizeField(campground.campCode),
    campgroundName: sanitizeField(campground.name),
    campgroundType: sanitizeField(campground.campgroundType, "public"),
    billing: {
      status: sanitizeField(license.status, "inactive"),
      tier: sanitizeField(license.tier, "Starter"),
      interval: sanitizeField(license.interval, "Monthly"),
      licenseKey: sanitizeField(license.licenseKey),
      renewalDate: sanitizeField(license.renewalDate),
      trialEndsAt: sanitizeField(license.trialEndsAt),
      seatLimit: Number(license.seatLimit || 0) || null,
      billingPortalURL: sanitizeField(license.billingPortalURL)
    }
  };
}

function readJsonBody(request) {
  return new Promise((resolve, reject) => {
    let body = "";
    request.on("data", (chunk) => {
      body += chunk.toString("utf8");
      if (body.length > 1024 * 1024) {
        reject(new Error("Request body too large."));
      }
    });
    request.on("end", () => {
      if (!body.trim()) {
        resolve({});
        return;
      }
      try {
        resolve(JSON.parse(body));
      } catch (error) {
        reject(new Error("Invalid JSON body."));
      }
    });
    request.on("error", reject);
  });
}

function readRawBody(request) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    request.on("data", (chunk) => {
      chunks.push(chunk);
      size += chunk.length;
      if (size > 1024 * 1024) {
        reject(new Error("Request body too large."));
      }
    });
    request.on("end", () => {
      resolve(Buffer.concat(chunks));
    });
    request.on("error", reject);
  });
}

function parseJsonBuffer(buffer) {
  if (!buffer || buffer.length === 0) {
    return {};
  }
  try {
    return JSON.parse(buffer.toString("utf8"));
  } catch (error) {
    throw new Error("Invalid JSON body.");
  }
}

function seatLimitForLicensePrefix(prefix, customSiteLimit) {
  switch (prefix) {
    case "S":
      return 49;
    case "M":
      return 100;
    case "L":
      return 200;
    case "C":
      return Number(customSiteLimit || 0) || null;
    default:
      return null;
  }
}

function tierForLicensePrefix(prefix) {
  switch (prefix) {
    case "S":
      return "Small";
    case "M":
      return "Medium";
    case "L":
      return "Large";
    case "C":
      return "XL";
    default:
      return "Starter";
  }
}

function intervalFromAnnualPricing() {
  return "Annual";
}

function generateCampCode(campgroundName, existingCampgrounds) {
  const normalized = slugLetters(campgroundName);
  const base = (normalized || "CAMP").slice(0, 6);
  let suffix = 100;
  let candidate = `${base}${suffix}`;

  const existing = new Set(existingCampgrounds.map((campground) => sanitizeField(campground.campCode).toUpperCase()));
  while (existing.has(candidate)) {
    suffix += 1;
    candidate = `${base}${suffix}`;
  }

  return candidate;
}

function generateAdminMemberNumber(campCode, members) {
  const existing = new Set(members.map((member) => sanitizeField(member.memberNumber).toUpperCase()));
  let suffix = Math.floor(100000 + Math.random() * 900000);
  let candidate = `${campCode}-ADMIN-${suffix}`;
  while (existing.has(candidate)) {
    suffix = Math.floor(100000 + Math.random() * 900000);
    candidate = `${campCode}-ADMIN-${suffix}`;
  }
  return candidate;
}

function authorizedSecretMatches(request) {
  if (!config.provisioningSharedSecret) {
    return false;
  }

  const header = request.headers["x-campvibe-provisioning-secret"];
  return sanitizeField(header) === config.provisioningSharedSecret;
}

function secureCompareHex(actualHex, expectedHex) {
  const actual = Buffer.from(sanitizeField(actualHex), "hex");
  const expected = Buffer.from(sanitizeField(expectedHex), "hex");
  if (actual.length === 0 || expected.length === 0 || actual.length !== expected.length) {
    return false;
  }
  return crypto.timingSafeEqual(actual, expected);
}

function verifyEmergencyPushSignature(request, rawBody) {
  if (!config.emergencyPushSigningSecret) {
    throw new Error("Emergency push signing is not configured.");
  }

  const timestampHeader = sanitizeField(request.headers["x-campvibe-timestamp"]);
  const signatureHeader = sanitizeField(request.headers["x-campvibe-signature"]);
  if (!timestampHeader || !signatureHeader) {
    throw new Error("Missing signed emergency request headers.");
  }

  const timestamp = Number(timestampHeader);
  if (!Number.isFinite(timestamp)) {
    throw new Error("Invalid emergency request timestamp.");
  }

  const now = Math.floor(Date.now() / 1000);
  if (Math.abs(now - timestamp) > emergencyPushMaxClockSkewSeconds) {
    throw new Error("Emergency request timestamp expired.");
  }

  const hmac = crypto.createHmac("sha256", config.emergencyPushSigningSecret);
  hmac.update(`${timestampHeader}.`);
  hmac.update(rawBody);
  const expectedSignature = hmac.digest("hex");

  if (!secureCompareHex(signatureHeader, expectedSignature)) {
    throw new Error("Emergency request signature is invalid.");
  }
}

function createOpaqueToken(byteLength = 32) {
  return base64url(crypto.randomBytes(byteLength));
}

function cleanupExpiredEmergencyChallenges() {
  const now = Date.now();
  for (const [challengeID, record] of emergencySenderChallenges.entries()) {
    if (record.expiresAtMs <= now) {
      emergencySenderChallenges.delete(challengeID);
    }
  }
}

function createEmergencySenderChallenge(payload) {
  cleanupExpiredEmergencyChallenges();
  const challengeID = crypto.randomUUID();
  const challenge = crypto.randomBytes(32).toString("base64");
  const expiresAtMs = Date.now() + (config.emergencyChallengeLifetimeSeconds * 1000);

  const record = {
    challengeID,
    challenge,
    expiresAtMs,
    campgroundCode: sanitizeField(payload.campgroundCode).toUpperCase(),
    senderEmail: sanitizeField(payload.senderEmail).toLowerCase(),
    senderName: sanitizeField(payload.senderName),
    senderRoleNames: Array.isArray(payload.senderRoleNames)
      ? payload.senderRoleNames.map((value) => sanitizeField(value)).filter(Boolean)
      : [],
    deviceToken: sanitizeField(payload.deviceToken)
  };

  emergencySenderChallenges.set(challengeID, record);

  return {
    challengeID,
    challenge,
    expiresAt: new Date(expiresAtMs).toISOString()
  };
}

function consumeEmergencySenderChallenge({ challengeID, campgroundCode, senderEmail, deviceToken }) {
  cleanupExpiredEmergencyChallenges();
  const record = emergencySenderChallenges.get(challengeID);
  if (!record) {
    throw new Error("Emergency sender challenge is missing or expired.");
  }

  if (
    record.campgroundCode !== sanitizeField(campgroundCode).toUpperCase() ||
    record.senderEmail !== sanitizeField(senderEmail).toLowerCase() ||
    record.deviceToken !== sanitizeField(deviceToken)
  ) {
    throw new Error("Emergency sender challenge does not match this sender.");
  }

  emergencySenderChallenges.delete(challengeID);
  return record;
}

function decodeBase64Field(value) {
  const normalized = sanitizeField(value)
    .replace(/-/g, "+")
    .replace(/_/g, "/");
  if (!normalized) {
    return null;
  }
  try {
    const buffer = Buffer.from(normalized, "base64");
    return buffer.length > 0 ? buffer : null;
  } catch (error) {
    return null;
  }
}

function validateDeviceTrustEvidence(deviceTrust, challengeRecord) {
  const provider = sanitizeField(deviceTrust?.provider);
  const challenge = sanitizeField(deviceTrust?.challenge);

  if (!provider || challenge !== challengeRecord.challenge) {
    throw new Error("Device trust evidence does not match the issued challenge.");
  }

  if (provider === "appAttest") {
    const keyID = sanitizeField(deviceTrust?.keyID);
    const assertion = decodeBase64Field(deviceTrust?.assertion);
    const attestationObject = deviceTrust?.attestationObject
      ? decodeBase64Field(deviceTrust.attestationObject)
      : Buffer.from("attested");

    if (!keyID || !assertion || !attestationObject) {
      throw new Error("App Attest evidence is incomplete.");
    }

    return {
      provider,
      keyID,
      verified: false
    };
  }

  if (provider === "deviceCheck") {
    const deviceCheckToken = decodeBase64Field(deviceTrust?.deviceCheckToken);
    if (!deviceCheckToken) {
      throw new Error("DeviceCheck evidence is incomplete.");
    }

    return {
      provider,
      keyID: "",
      verified: false
    };
  }

  throw new Error("Unsupported device trust provider.");
}

function signEmergencySenderToken(claims) {
  if (!config.emergencySenderTokenSecret) {
    throw new Error("Emergency sender token signing is not configured.");
  }

  const header = {
    alg: "HS256",
    typ: "JWT"
  };
  const encodedHeader = base64url(JSON.stringify(header));
  const encodedClaims = base64url(JSON.stringify(claims));
  const body = `${encodedHeader}.${encodedClaims}`;
  const signature = crypto
    .createHmac("sha256", config.emergencySenderTokenSecret)
    .update(body)
    .digest();

  return `${body}.${base64url(signature)}`;
}

function issueEmergencySenderToken({ campgroundCode, senderEmail, senderName, senderRoleNames, deviceToken, deviceTrustProvider }) {
  const issuedAt = Math.floor(Date.now() / 1000);
  const expiresAt = issuedAt + config.emergencySenderTokenLifetimeSeconds;
  const claims = {
    iss: "campvibe-api",
    aud: "campvibe-emergency-send",
    sub: sanitizeField(senderEmail).toLowerCase(),
    campgroundCode: sanitizeField(campgroundCode).toUpperCase(),
    senderName: sanitizeField(senderName),
    senderRoleNames,
    deviceToken: sanitizeField(deviceToken),
    deviceTrustProvider: sanitizeField(deviceTrustProvider),
    iat: issuedAt,
    exp: expiresAt,
    jti: crypto.randomUUID()
  };

  return {
    token: signEmergencySenderToken(claims),
    expiresAt: new Date(expiresAt * 1000).toISOString()
  };
}

function verifyEmergencySenderToken(request) {
  if (!config.emergencySenderTokenSecret) {
    throw new Error("Emergency sender token verification is not configured.");
  }

  const authorizationHeader = sanitizeField(request.headers.authorization);
  if (!authorizationHeader.startsWith("Bearer ")) {
    throw new Error("Missing emergency sender bearer token.");
  }

  const token = authorizationHeader.slice("Bearer ".length).trim();
  const parts = token.split(".");
  if (parts.length !== 3) {
    throw new Error("Emergency sender bearer token is invalid.");
  }

  const [encodedHeader, encodedClaims, encodedSignature] = parts;
  const expectedSignature = crypto
    .createHmac("sha256", config.emergencySenderTokenSecret)
    .update(`${encodedHeader}.${encodedClaims}`)
    .digest();
  const providedSignature = decodeBase64Field(encodedSignature);

  if (!providedSignature || providedSignature.length !== expectedSignature.length || crypto.timingSafeEqual(providedSignature, expectedSignature) === false) {
    throw new Error("Emergency sender bearer token signature is invalid.");
  }

  const claimsBuffer = decodeBase64Field(encodedClaims);
  if (!claimsBuffer) {
    throw new Error("Emergency sender bearer token claims are invalid.");
  }

  let claims;
  try {
    claims = JSON.parse(claimsBuffer.toString("utf8"));
  } catch (error) {
    throw new Error("Emergency sender bearer token claims are invalid.");
  }

  const now = Math.floor(Date.now() / 1000);
  if (!Number.isFinite(Number(claims.exp)) || Number(claims.exp) <= now) {
    throw new Error("Emergency sender bearer token expired.");
  }

  return claims;
}

function corsHeadersForRequest(request) {
  const origin = sanitizeField(request.headers.origin);
  const allowOrigin = config.allowedOrigins.includes(origin) ? origin : config.allowedOrigins[0] || "";
  return {
    "Access-Control-Allow-Origin": allowOrigin,
    "Access-Control-Allow-Methods": "GET,POST,OPTIONS",
    "Access-Control-Allow-Headers": "Authorization, Content-Type, X-CampVibe-Provisioning-Secret, X-CampVibe-Signature, X-CampVibe-Timestamp",
    "Access-Control-Max-Age": "86400",
    "Vary": "Origin"
  };
}

function trimmedPublicBaseURL() {
  return sanitizeField(config.publicBaseURL).replace(/\/+$/, "");
}

function publicEndpointURL(pathname) {
  const baseURL = trimmedPublicBaseURL();
  if (!baseURL) {
    return pathname;
  }
  return `${baseURL}${pathname.startsWith("/") ? pathname : `/${pathname}`}`;
}

function randomTemporaryPassword(length = 14) {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%";
  const bytes = crypto.randomBytes(length);
  let result = "";
  for (let index = 0; index < length; index += 1) {
    result += alphabet[bytes[index] % alphabet.length];
  }
  return result;
}

function hashPassword(password) {
  const salt = crypto.randomBytes(16).toString("hex");
  const derivedKey = crypto.scryptSync(password, salt, 64).toString("hex");
  return { salt, hash: derivedKey };
}

function verifyPassword(password, passwordRecord) {
  const salt = sanitizeField(passwordRecord?.salt);
  const expectedHash = sanitizeField(passwordRecord?.hash);
  if (!salt || !expectedHash || !password) {
    return false;
  }

  const derivedKey = crypto.scryptSync(password, salt, 64).toString("hex");
  const derivedBuffer = Buffer.from(derivedKey, "hex");
  const expectedBuffer = Buffer.from(expectedHash, "hex");
  if (derivedBuffer.length !== expectedBuffer.length) {
    return false;
  }

  return crypto.timingSafeEqual(derivedBuffer, expectedBuffer);
}

async function authenticateAdminAccount({ email, password, campgroundCode }) {
  const normalizedEmail = sanitizeField(email).toLowerCase();
  const normalizedCampCode = sanitizeField(campgroundCode).toUpperCase();
  const normalizedPassword = sanitizeField(password);

  if (!normalizedEmail || !normalizedPassword) {
    throw new Error("Email and password are required.");
  }

  const adminAccounts = await loadAdminAccounts();
  const campgrounds = await loadCampgrounds();
  const members = await loadMembers();

  let matchingAccounts = adminAccounts.filter((account) =>
    sanitizeField(account.emailAddress).toLowerCase() === normalizedEmail
  );

  if (normalizedCampCode) {
    matchingAccounts = matchingAccounts.filter((account) =>
      sanitizeField(account.campCode).toUpperCase() === normalizedCampCode
    );
  }

  if (matchingAccounts.length === 0) {
    throw new Error("That CampVibe account was not recognized.");
  }

  if (matchingAccounts.length > 1 && !normalizedCampCode) {
    throw new Error("Campground code is required for this account.");
  }

  const account = matchingAccounts.find((candidate) =>
    verifyPassword(normalizedPassword, candidate.password)
  );

  if (!account) {
    throw new Error("That CampVibe account was not recognized.");
  }

  const campCode = sanitizeField(account.campCode).toUpperCase();
  const campground = campgrounds.find((candidate) =>
    sanitizeField(candidate.campCode).toUpperCase() === campCode
  );
  const member = members.find((candidate) =>
    sanitizeField(candidate.memberNumber).toUpperCase() === sanitizeField(account.memberNumber).toUpperCase()
  );

  return {
    campCode,
    campgroundName: sanitizeField(account.campgroundName, sanitizeField(campground?.name)),
    fullName: sanitizeField(account.fullName, sanitizeField(member?.name)),
    emailAddress: sanitizeField(account.emailAddress),
    memberNumber: sanitizeField(account.memberNumber),
    role: sanitizeField(account.role, "campgroundAdmin"),
    passwordResetRequired: Boolean(account.passwordResetRequired),
    campground: campgroundLicensePayload(campground),
    member: member
      ? {
          name: sanitizeField(member.name),
          memberNumber: sanitizeField(member.memberNumber),
          siteNumber: sanitizeField(member.siteNumber),
          badge: sanitizeField(member.badge)
        }
      : null
  };
}

function clientAddressForRequest(request) {
  const forwardedFor = sanitizeField(request.headers["x-forwarded-for"]);
  if (forwardedFor) {
    return forwardedFor.split(",")[0].trim();
  }
  return sanitizeField(request.socket?.remoteAddress, "unknown");
}

function enforcePasswordResetRateLimit(request) {
  const clientAddress = clientAddressForRequest(request);
  const now = Date.now();
  const recentRequests = (passwordResetRequestLog.get(clientAddress) || [])
    .filter((timestamp) => now - timestamp < passwordResetRateLimitWindowMs);

  if (recentRequests.length >= passwordResetMaxRequestsPerWindow) {
    throw new Error("Too many password reset requests. Please wait and try again.");
  }

  recentRequests.push(now);
  passwordResetRequestLog.set(clientAddress, recentRequests);
}

function passwordResetEmailText(newPassword) {
  return `Please see use your new password ${newPassword}. If you did not request a password reset please request a new password reset and change your password now.`;
}

function guestAccountInviteEmailText({
  guestFirstName,
  camperName,
  camperSiteNumber,
  campgroundName,
  accountCreationLink
}) {
  return [
    `Hello ${guestFirstName},`,
    "",
    `You have been registered as a guest of ${camperName} for ${camperSiteNumber} at ${campgroundName}.`,
    "",
    "If you would like to registerer a camper profile please click the link to verify your account and set your password.",
    `Account Creation Link: ${accountCreationLink}`,
    "",
    "If you do not want to create an account you information will be removed once you have departed the campground.",
    "",
    "Thank you",
    `${campgroundName} Management`
  ].join("\r\n");
}

function smtpReadResponse(socket) {
  return new Promise((resolve, reject) => {
    let buffer = "";

    const cleanup = () => {
      socket.off("data", onData);
      socket.off("error", onError);
      socket.off("close", onClose);
    };

    const onError = (error) => {
      cleanup();
      reject(error);
    };

    const onClose = () => {
      cleanup();
      reject(new Error("SMTP connection closed unexpectedly."));
    };

    const onData = (chunk) => {
      buffer += chunk.toString("utf8");
      const lines = buffer.split(/\r?\n/).filter(Boolean);
      if (lines.length === 0) {
        return;
      }
      const lastLine = lines[lines.length - 1];
      if (/^\d{3} /.test(lastLine)) {
        cleanup();
        resolve({
          code: Number(lastLine.slice(0, 3)),
          message: buffer
        });
      }
    };

    socket.on("data", onData);
    socket.on("error", onError);
    socket.on("close", onClose);
  });
}

function smtpWriteLine(socket, line) {
  return new Promise((resolve, reject) => {
    socket.write(`${line}\r\n`, (error) => {
      if (error) {
        reject(error);
        return;
      }
      resolve();
    });
  });
}

async function smtpExpect(socket, command, expectedCodes) {
  if (command !== null) {
    await smtpWriteLine(socket, command);
  }
  const response = await smtpReadResponse(socket);
  if (!expectedCodes.includes(response.code)) {
    throw new Error(`SMTP error ${response.code}: ${response.message.trim()}`);
  }
  return response;
}

function buildPasswordResetMessage({ email, newPassword }) {
  const headers = [
    `From: ${config.smtpFrom}`,
    `To: ${email}`,
    "Subject: Password Reset",
    "MIME-Version: 1.0",
    "Content-Type: text/plain; charset=utf-8",
    "Content-Transfer-Encoding: 7bit"
  ];

  return `${headers.join("\r\n")}\r\n\r\n${passwordResetEmailText(newPassword)}\r\n`;
}

function buildGuestAccountInviteMessage({
  guestEmail,
  guestFirstName,
  camperName,
  camperSiteNumber,
  campgroundName,
  accountCreationLink
}) {
  const headers = [
    `From: ${config.smtpFrom}`,
    `To: ${guestEmail}`,
    `Subject: ${campgroundName} Guest Registration/Account`,
    "MIME-Version: 1.0",
    "Content-Type: text/plain; charset=utf-8",
    "Content-Transfer-Encoding: 7bit"
  ];

  return `${headers.join("\r\n")}\r\n\r\n${guestAccountInviteEmailText({
    guestFirstName,
    camperName,
    camperSiteNumber,
    campgroundName,
    accountCreationLink
  })}\r\n`;
}

async function sendPasswordResetEmail({ email, newPassword }) {
  if (!config.smtpHost || !config.smtpUser || !config.smtpPassword) {
    throw new Error("SMTP password reset delivery is not configured.");
  }

  const socket = await new Promise((resolve, reject) => {
    const smtpSocket = tls.connect({
      host: config.smtpHost,
      port: config.smtpPort,
      servername: config.smtpHost,
      rejectUnauthorized: true
    }, () => {
      resolve(smtpSocket);
    });

    smtpSocket.once("error", reject);
  });

  try {
    await smtpExpect(socket, null, [220]);
    await smtpExpect(socket, `EHLO ${os.hostname() || "campvibe.app"}`, [250]);
    await smtpExpect(socket, "AUTH LOGIN", [334]);
    await smtpExpect(socket, Buffer.from(config.smtpUser, "utf8").toString("base64"), [334]);
    await smtpExpect(socket, Buffer.from(config.smtpPassword, "utf8").toString("base64"), [235]);
    await smtpExpect(socket, `MAIL FROM:<${config.smtpFrom}>`, [250]);
    await smtpExpect(socket, `RCPT TO:<${email}>`, [250, 251]);
    await smtpExpect(socket, "DATA", [354]);
    await smtpExpect(socket, `${buildPasswordResetMessage({ email, newPassword })}\r\n.`, [250]);
    await smtpExpect(socket, "QUIT", [221]);
  } finally {
    socket.end();
  }
}

async function sendGuestAccountInviteEmail({
  guestEmail,
  guestFirstName,
  camperName,
  camperSiteNumber,
  campgroundName,
  accountCreationLink
}) {
  if (!config.smtpHost || !config.smtpUser || !config.smtpPassword) {
    throw new Error("SMTP guest account invite delivery is not configured.");
  }

  const socket = await new Promise((resolve, reject) => {
    const smtpSocket = tls.connect({
      host: config.smtpHost,
      port: config.smtpPort,
      servername: config.smtpHost,
      rejectUnauthorized: true
    }, () => {
      resolve(smtpSocket);
    });

    smtpSocket.once("error", reject);
  });

  try {
    await smtpExpect(socket, null, [220]);
    await smtpExpect(socket, `EHLO ${os.hostname() || "campvibe.app"}`, [250]);
    await smtpExpect(socket, "AUTH LOGIN", [334]);
    await smtpExpect(socket, Buffer.from(config.smtpUser, "utf8").toString("base64"), [334]);
    await smtpExpect(socket, Buffer.from(config.smtpPassword, "utf8").toString("base64"), [235]);
    await smtpExpect(socket, `MAIL FROM:<${config.smtpFrom}>`, [250]);
    await smtpExpect(socket, `RCPT TO:<${guestEmail}>`, [250, 251]);
    await smtpExpect(socket, "DATA", [354]);
    await smtpExpect(socket, `${buildGuestAccountInviteMessage({
      guestEmail,
      guestFirstName,
      camperName,
      camperSiteNumber,
      campgroundName,
      accountCreationLink
    })}\r\n.`, [250]);
    await smtpExpect(socket, "QUIT", [221]);
  } finally {
    socket.end();
  }
}

function apnsHost() {
  return config.apnsUseSandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
}

function base64url(input) {
  return Buffer.from(input)
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/g, "");
}

function apnsJwtToken() {
  if (!config.apnsKeyID || !config.apnsTeamID || !config.apnsPrivateKeyPath) {
    throw new Error("APNS_KEY_ID, APNS_TEAM_ID, and APNS_PRIVATE_KEY_PATH must be configured.");
  }

  const privateKey = fs.readFileSync(config.apnsPrivateKeyPath, "utf8");
  const header = {
    alg: "ES256",
    kid: config.apnsKeyID
  };
  const claims = {
    iss: config.apnsTeamID,
    iat: Math.floor(Date.now() / 1000)
  };

  const encodedHeader = base64url(JSON.stringify(header));
  const encodedClaims = base64url(JSON.stringify(claims));
  const body = `${encodedHeader}.${encodedClaims}`;

  const signature = crypto.sign("sha256", Buffer.from(body), {
    key: privateKey,
    dsaEncoding: "ieee-p1363"
  });

  return `${body}.${base64url(signature)}`;
}

function roleNamesForAudience(audience) {
  switch (sanitizeField(audience)) {
    case "Everyone":
      return [];
    case "All Campers":
      return ["Day Passer", "Extended Day Passer", "Multi Passer", "Nightly Camper", "Seasonal Camper"];
    case "Day Passers":
      return ["Day Passer"];
    case "Extended Day Passers":
      return ["Extended Day Passer"];
    case "Multi Passers":
      return ["Multi Passer"];
    case "Nightly Campers":
      return ["Nightly Camper"];
    case "Seasonal Campers":
      return ["Seasonal Camper"];
    case "Moderators":
      return ["Moderator Camper"];
    case "Park Rangers":
      return ["Park Ranger"];
    case "Staff":
      return ["Staff Camper"];
    case "Admins":
      return ["Admin Camper"];
    case "Campground Management":
      return ["Park Ranger", "Staff Camper", "Admin Camper"];
    default:
      return [];
  }
}

function registrationMatchesAudience(registration, audienceRoleNames) {
  if (audienceRoleNames.length === 0) {
    return sanitizeField(registration.pushEnabled, "true").toLowerCase() !== "false";
  }
  const registrationRoleNames = Array.isArray(registration.roleNames)
    ? registration.roleNames.map((value) => sanitizeField(value))
    : [];
  return sanitizeField(registration.pushEnabled, "true").toLowerCase() !== "false" &&
    registrationRoleNames.some((roleName) => audienceRoleNames.includes(roleName));
}

function senderCanIssueEmergencyPush(senderRoleNames) {
  const allowedRoleNames = ["Park Ranger", "Staff Camper", "Admin Camper"];
  return senderRoleNames.some((roleName) => allowedRoleNames.includes(roleName));
}

async function verifyRegisteredEmergencySender({ campgroundCode, senderEmail, deviceToken, senderRoleNames }) {
  const normalizedCampgroundCode = sanitizeField(campgroundCode).toUpperCase();
  const normalizedSenderEmail = sanitizeField(senderEmail).toLowerCase();
  const normalizedDeviceToken = sanitizeField(deviceToken);
  const normalizedSenderRoleNames = Array.isArray(senderRoleNames)
    ? senderRoleNames.map((value) => sanitizeField(value)).filter(Boolean)
    : [];

  if (!normalizedCampgroundCode || !normalizedSenderEmail || !normalizedDeviceToken) {
    throw new Error("Missing sender identity for emergency push.");
  }

  const registrations = await loadDeviceRegistrations();
  const registration = registrations.find((entry) =>
    sanitizeField(entry.campgroundCode).toUpperCase() === normalizedCampgroundCode &&
    sanitizeField(entry.email).toLowerCase() === normalizedSenderEmail &&
    sanitizeField(entry.deviceToken) === normalizedDeviceToken &&
    sanitizeField(entry.pushEnabled, "true").toLowerCase() !== "false"
  );

  if (!registration) {
    throw new Error("Emergency sender is not a registered device for this campground.");
  }

  const registeredRoleNames = Array.isArray(registration.roleNames)
    ? registration.roleNames.map((value) => sanitizeField(value)).filter(Boolean)
    : [];

  if (senderCanIssueEmergencyPush(registeredRoleNames) === false) {
    throw new Error("Emergency sender is not authorized to issue alerts.");
  }

  const senderClaimsAllowedRole = senderCanIssueEmergencyPush(normalizedSenderRoleNames);
  if (!senderClaimsAllowedRole) {
    throw new Error("Emergency sender role claims are not authorized.");
  }

  return {
    registration,
    registeredRoleNames
  };
}

async function verifyEmergencySender(payload) {
  return verifyRegisteredEmergencySender({
    campgroundCode: payload.campgroundCode,
    senderEmail: payload.senderEmail,
    deviceToken: payload.deviceToken,
    senderRoleNames: payload.senderRoleNames
  });
}

function sendApnsPush(deviceToken, payload) {
  return new Promise((resolve, reject) => {
    const jwt = apnsJwtToken();
    const request = https.request({
      host: apnsHost(),
      port: 443,
      path: `/3/device/${encodeURIComponent(deviceToken)}`,
      method: "POST",
      headers: {
        authorization: `bearer ${jwt}`,
        "apns-topic": config.apnsBundleID,
        "apns-push-type": "alert",
        "content-type": "application/json"
      }
    }, (response) => {
      let responseBody = "";
      response.on("data", (chunk) => {
        responseBody += chunk.toString("utf8");
      });
      response.on("end", () => {
        if (response.statusCode && response.statusCode >= 200 && response.statusCode < 300) {
          resolve();
          return;
        }
        reject(new Error(`APNs error ${response.statusCode || 0}: ${responseBody}`));
      });
    });

    request.on("error", reject);
    request.write(JSON.stringify(payload));
    request.end();
  });
}

async function sendEmergencyPushNotification({ campgroundCode, title, body, audience }) {
  const audienceRoleNames = roleNamesForAudience(audience);
  const deviceRegistrations = await loadDeviceRegistrations();
  const matchingRegistrations = deviceRegistrations.filter((registration) => {
    return sanitizeField(registration.campgroundCode).toUpperCase() === sanitizeField(campgroundCode).toUpperCase() &&
      sanitizeField(registration.deviceToken) &&
      registrationMatchesAudience(registration, audienceRoleNames);
  });

  const uniqueTokens = Array.from(new Set(matchingRegistrations.map((registration) => sanitizeField(registration.deviceToken))));
  const apsPayload = {
    aps: {
      alert: {
        title,
        body
      },
      sound: "default"
    },
    campCode: campgroundCode,
    audience
  };

  const results = await Promise.allSettled(uniqueTokens.map((token) => sendApnsPush(token, apsPayload)));
  const sentCount = results.filter((result) => result.status === "fulfilled").length;
  const failed = results
    .map((result, index) => ({ result, token: uniqueTokens[index] }))
    .filter(({ result }) => result.status === "rejected")
    .map(({ result, token }) => ({
      token,
      error: result.reason?.message || "Unknown APNs error"
    }));

  return {
    audience,
    attemptedDeviceCount: uniqueTokens.length,
    sentCount,
    failed
  };
}

async function provisionCampgroundPurchase(payload) {
  const campgrounds = await loadCampgrounds();
  const members = await loadMembers();
  const adminAccounts = await loadAdminAccounts();

  const campgroundName = sanitizeField(payload.campgroundName);
  const campgroundAddress = sanitizeField(payload.campgroundAddress);
  const campgroundSize = sanitizeField(payload.campgroundSize);
  const licenseKey = sanitizeField(payload.licenseKey).toUpperCase();
  const authorizedName = sanitizeField(payload.authorizedName);
  const authorizedTitle = sanitizeField(payload.authorizedTitle);
  const authorizedEmail = sanitizeField(payload.authorizedEmail);
  const authorizedPhone = sanitizeField(payload.authorizedPhone);
  const annualPrice = sanitizeField(payload.annualPrice);
  const setupFee = sanitizeField(payload.setupFee);
  const notes = sanitizeField(payload.notes);
  const campgroundType = sanitizeField(payload.campgroundType, "private-members-only");

  if (!campgroundName || !licenseKey || !authorizedName || !authorizedEmail) {
    throw new Error("Missing required provisioning fields.");
  }

  const licensePrefix = licenseKey.charAt(0);
  const existingLicenseMatch = campgrounds.find((campground) =>
    sanitizeField(campground?.license?.licenseKey).toUpperCase() === licenseKey
  );
  if (existingLicenseMatch) {
    throw new Error(`A campground already exists for license key ${licenseKey}.`);
  }

  const campCode = generateCampCode(campgroundName, campgrounds);
  const memberNumber = generateAdminMemberNumber(campCode, members);
  const seatLimit = seatLimitForLicensePrefix(licensePrefix, payload.customSiteLimit);
  const tier = tierForLicensePrefix(licensePrefix);
  const renewalDate = new Date();
  renewalDate.setFullYear(renewalDate.getFullYear() + 1);
  const existingAdminAccount = adminAccounts.find((account) =>
    sanitizeField(account.emailAddress).toLowerCase() === authorizedEmail.toLowerCase() &&
    sanitizeField(account.campCode).toUpperCase() === campCode
  );
  if (existingAdminAccount) {
    throw new Error(`An admin account already exists for ${authorizedEmail} in ${campCode}.`);
  }

  const temporaryPassword = randomTemporaryPassword();
  const passwordRecord = hashPassword(temporaryPassword);

  const newCampground = {
    campCode,
    name: campgroundName,
    campgroundType,
    contact: {
      name: authorizedName,
      title: authorizedTitle,
      email: authorizedEmail,
      phone: authorizedPhone,
      address: campgroundAddress,
      annualPrice,
      setupFee,
      notes
    },
    license: {
      status: "active",
      tier,
      interval: intervalFromAnnualPricing(),
      licenseKey,
      renewalDate: renewalDate.toISOString().slice(0, 10),
      trialEndsAt: "",
      seatLimit,
      billingPortalURL: `${config.billingPortalBaseURL}/${encodeURIComponent(campCode)}`
    }
  };

  const newMember = {
    campCode,
    memberNumber,
    name: authorizedName,
    campgroundName,
    siteNumber: "",
    badge: "Over 21",
    emailAddress: authorizedEmail,
    role: "admin",
    title: authorizedTitle,
    phoneNumber: authorizedPhone,
    isCampgroundOwner: true
  };

  const newAdminAccount = {
    id: crypto.randomUUID(),
    campCode,
    campgroundName,
    emailAddress: authorizedEmail,
    fullName: authorizedName,
    phoneNumber: authorizedPhone,
    role: "campgroundAdmin",
    memberNumber,
    passwordResetRequired: true,
    createdAt: new Date().toISOString(),
    password: passwordRecord
  };

  campgrounds.push(newCampground);
  members.push(newMember);
  adminAccounts.push(newAdminAccount);

  await saveCampgrounds(campgrounds);
  await saveMembers(members);
  await saveAdminAccounts(adminAccounts);

  return {
    campCode,
    memberNumber,
    licenseKey,
    campgroundName,
    authorizedAdmin: {
      name: authorizedName,
      email: authorizedEmail
    },
    adminAccount: {
      emailAddress: authorizedEmail,
      role: "campgroundAdmin",
      memberNumber,
      temporaryPassword,
      passwordResetRequired: true
    }
  };
}

function buildBillingCheckoutURL({ campCode, tier, interval }) {
  const url = new URL(config.billingCheckoutBaseURL);
  url.searchParams.set("campCode", campCode);
  if (tier) {
    url.searchParams.set("tier", tier);
  }
  if (interval) {
    url.searchParams.set("interval", interval);
  }
  return url.toString();
}

function buildBillingPortalURL(campground) {
  const explicitPortalURL = sanitizeField(campground?.license?.billingPortalURL);
  if (explicitPortalURL) {
    return explicitPortalURL;
  }
  const campCode = sanitizeField(campground?.campCode);
  if (!campCode) {
    return "";
  }
  return `${config.billingPortalBaseURL}/${encodeURIComponent(campCode)}`;
}

function buildPassPayload({ campCode, memberNumber, member, query }) {
  const name = sanitizeField(query.get("name"), sanitizeField(member?.name, "CampVibe Member"));
  const campgroundName = sanitizeField(
    query.get("campgroundName"),
    sanitizeField(member?.campgroundName, campCode)
  );
  const siteNumber = sanitizeField(query.get("siteNumber"), sanitizeField(member?.siteNumber));
  const badge = sanitizeField(query.get("badge"), sanitizeField(member?.badge));
  const emailAddress = sanitizeField(query.get("email"), sanitizeField(member?.emailAddress));

  return {
    campCode,
    memberNumber,
    name,
    campgroundName,
    siteNumber,
    badge,
    emailAddress
  };
}

function createPassJson(payload) {
  const fields = {
    headerFields: [
      {
        key: "site",
        label: "SITE",
        value: payload.siteNumber || "Unassigned"
      }
    ],
    primaryFields: [
      {
        key: "member_name",
        label: "MEMBER",
        value: payload.name
      }
    ],
    secondaryFields: [
      {
        key: "campground",
        label: "CAMPGROUND",
        value: payload.campgroundName
      },
      {
        key: "member_number",
        label: "MEMBER #",
        value: payload.memberNumber
      }
    ],
    auxiliaryFields: [],
    backFields: [
      {
        key: "camp_code",
        label: "Camp Code",
        value: payload.campCode
      }
    ]
  };

  if (payload.badge) {
    fields.auxiliaryFields.push({
      key: "age_badge",
      label: "AGE BADGE",
      value: payload.badge
    });
  }

  if (payload.emailAddress) {
    fields.backFields.push({
      key: "email",
      label: "Email",
      value: payload.emailAddress
    });
  }

  return {
    formatVersion: 1,
    passTypeIdentifier: config.passTypeIdentifier,
    serialNumber: `${payload.campCode}-${payload.memberNumber}`,
    teamIdentifier: config.teamIdentifier,
    organizationName: config.organizationName,
    description: config.passDescription,
    logoText: payload.campgroundName,
    sharingProhibited: true,
    foregroundColor: config.foregroundColor,
    backgroundColor: config.backgroundColor,
    labelColor: config.labelColor,
    barcode: {
      message: payload.memberNumber,
      format: "PKBarcodeFormatQR",
      messageEncoding: "iso-8859-1",
      altText: payload.memberNumber
    },
    barcodes: [
      {
        message: payload.memberNumber,
        format: "PKBarcodeFormatQR",
        messageEncoding: "iso-8859-1",
        altText: payload.memberNumber
      }
    ],
    generic: fields
  };
}

async function ensureTemplateIsReady() {
  const missing = [];
  for (const fileName of requiredTemplateFiles) {
    const filePath = path.join(config.templateDir, fileName);
    try {
      await fsp.access(filePath, fs.constants.R_OK);
    } catch {
      missing.push(fileName);
    }
  }
  if (missing.length > 0) {
    throw new Error(`Missing required pass template files: ${missing.join(", ")}`);
  }
}

async function applyBadgeArtwork(outputDir, badge) {
  const badgeFileName = badgeTemplateFiles[badge];
  if (!badgeFileName) {
    return;
  }

  const sourcePath = path.join(config.templateDir, badgeFileName);
  try {
    await fsp.access(sourcePath, fs.constants.R_OK);
  } catch {
    throw new Error(`Missing badge artwork for "${badge}": ${badgeFileName}`);
  }

  await fsp.copyFile(sourcePath, path.join(outputDir, "thumbnail.png"));
}

async function createTempDir() {
  return fsp.mkdtemp(path.join(os.tmpdir(), "campvibe-pass-"));
}

async function copyTemplateToDirectory(outputDir) {
  const entries = await fsp.readdir(config.templateDir, { withFileTypes: true });
  for (const entry of entries) {
    if (entry.name.startsWith(".")) {
      continue;
    }
    const sourcePath = path.join(config.templateDir, entry.name);
    const targetPath = path.join(outputDir, entry.name);
    if (entry.isDirectory()) {
      await fsp.cp(sourcePath, targetPath, { recursive: true });
    } else if (entry.isFile()) {
      await fsp.copyFile(sourcePath, targetPath);
    }
  }
}

async function writeManifest(outputDir) {
  const entries = await fsp.readdir(outputDir, { withFileTypes: true });
  const manifest = {};

  for (const entry of entries) {
    if (!entry.isFile()) {
      continue;
    }
    if (entry.name === "manifest.json" || entry.name === "signature") {
      continue;
    }
    const filePath = path.join(outputDir, entry.name);
    const hash = crypto.createHash("sha1");
    hash.update(await fsp.readFile(filePath));
    manifest[entry.name] = hash.digest("hex");
  }

  const manifestPath = path.join(outputDir, "manifest.json");
  await fsp.writeFile(manifestPath, JSON.stringify(manifest, null, 2));
  return manifestPath;
}

function runCommand(command, args, options = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, options);
    let stderr = "";

    if (child.stderr) {
      child.stderr.on("data", (chunk) => {
        stderr += chunk.toString();
      });
    }

    child.on("error", reject);
    child.on("close", (code) => {
      if (code === 0) {
        resolve();
      } else {
        reject(new Error(`${command} exited with code ${code}: ${stderr.trim()}`));
      }
    });
  });
}

async function signManifest(outputDir) {
  const args = [
    "smime",
    "-binary",
    "-sign",
    "-certfile",
    config.wwdrCertificatePath,
    "-signer",
    config.signerCertificatePath,
    "-inkey",
    config.signerKeyPath,
    "-in",
    "manifest.json",
    "-out",
    "signature",
    "-outform",
    "DER"
  ];

  if (config.signerKeyPassphrase) {
    args.push("-passin", `pass:${config.signerKeyPassphrase}`);
  }

  await runCommand("openssl", args, { cwd: outputDir });
}

async function zipPassBundle(outputDir) {
  const outputFile = path.join(os.tmpdir(), `campvibe-${crypto.randomUUID()}.pkpass`);
  const args = ["-q", "-r", outputFile, "."];
  await runCommand("zip", args, { cwd: outputDir });
  return outputFile;
}

async function buildPkPass(payload) {
  if (!config.passTypeIdentifier || !config.teamIdentifier) {
    throw new Error("PASS_TYPE_IDENTIFIER and TEAM_IDENTIFIER must be configured.");
  }
  if (!config.wwdrCertificatePath || !config.signerCertificatePath || !config.signerKeyPath) {
    throw new Error("WWDR_CERT_PATH, SIGNER_CERT_PATH, and SIGNER_KEY_PATH must be configured.");
  }

  await ensureTemplateIsReady();

  const tempDir = await createTempDir();

  try {
    await copyTemplateToDirectory(tempDir);
    await applyBadgeArtwork(tempDir, payload.badge);
    await fsp.writeFile(
      path.join(tempDir, "pass.json"),
      JSON.stringify(createPassJson(payload), null, 2)
    );
    await writeManifest(tempDir);
    await signManifest(tempDir);
    const pkPassPath = await zipPassBundle(tempDir);
    const passBuffer = await fsp.readFile(pkPassPath);
    await fsp.rm(pkPassPath, { force: true });
    return passBuffer;
  } finally {
    await fsp.rm(tempDir, { recursive: true, force: true });
  }
}

function routeMatches(pathname, pattern) {
  const regex = new RegExp(`^${pattern.replace(/:[^/]+/g, "([^/]+)")}$`);
  const match = pathname.match(regex);
  if (!match) {
    return null;
  }
  return match.slice(1).map((value) => decodeURIComponent(value));
}

const server = http.createServer(async (request, response) => {
  try {
    const corsHeaders = corsHeadersForRequest(request);

    if (!request.url) {
      sendJson(response, 400, { error: "Missing request URL." }, corsHeaders);
      return;
    }

    if (request.method === "OPTIONS") {
      response.writeHead(204, corsHeaders);
      response.end();
      return;
    }

    const requestURL = new URL(request.url, `http://${request.headers.host || "localhost"}`);
    const { pathname, searchParams } = requestURL;

    if (request.method === "GET" && pathname === "/health") {
      const members = await loadMembers();
      const campgrounds = await loadCampgrounds();
      const adminAccounts = await loadAdminAccounts();
      const deviceRegistrations = await loadDeviceRegistrations();
      sendJson(response, 200, {
        ok: true,
        passTypeIdentifierConfigured: Boolean(config.passTypeIdentifier),
        signerConfigured: Boolean(
          config.wwdrCertificatePath &&
          config.signerCertificatePath &&
          config.signerKeyPath
        ),
        smtpConfigured: Boolean(config.smtpHost && config.smtpUser && config.smtpPassword),
        apnsConfigured: Boolean(config.apnsKeyID && config.apnsTeamID && config.apnsPrivateKeyPath),
        emergencySenderTokenConfigured: Boolean(config.emergencySenderTokenSecret),
        memberRecordCount: members.length,
        campgroundRecordCount: campgrounds.length,
        adminAccountRecordCount: adminAccounts.length,
        deviceRegistrationCount: deviceRegistrations.length,
        activeEmergencyChallengeCount: emergencySenderChallenges.size,
        allowedOrigins: config.allowedOrigins,
        publicBaseURL: trimmedPublicBaseURL(),
        provisioningPurchaseURL: publicEndpointURL("/provisioning/purchase"),
        passwordResetURL: publicEndpointURL("/auth/forgot-password"),
        deviceRegistrationURL: publicEndpointURL("/devices/register"),
        emergencySecurityChallengeURL: publicEndpointURL("/security/challenge"),
        emergencySenderTokenURL: publicEndpointURL("/auth/emergency-sender-token"),
        emergencyNotificationURL: publicEndpointURL("/notifications/emergency")
      }, corsHeaders);
      return;
    }

    if (request.method === "GET" && pathname === "/public-config") {
      sendJson(response, 200, {
        publicBaseURL: trimmedPublicBaseURL(),
        provisioningPurchaseURL: publicEndpointURL("/provisioning/purchase"),
        passwordResetURL: publicEndpointURL("/auth/forgot-password"),
        deviceRegistrationURL: publicEndpointURL("/devices/register"),
        deviceUnregistrationURL: publicEndpointURL("/devices/unregister"),
        emergencySecurityChallengeURL: publicEndpointURL("/security/challenge"),
        emergencySenderTokenURL: publicEndpointURL("/auth/emergency-sender-token"),
        emergencyNotificationURL: publicEndpointURL("/notifications/emergency"),
        billingCheckoutBaseURL: config.billingCheckoutBaseURL,
        billingPortalBaseURL: config.billingPortalBaseURL,
        allowedOrigins: config.allowedOrigins
      }, corsHeaders);
      return;
    }

    if (request.method === "GET" && pathname === "/members") {
      const members = await loadMembers();
      sendJson(response, 200, { members }, corsHeaders);
      return;
    }

    if (request.method === "GET" && pathname === "/campgrounds") {
      const campgrounds = await loadCampgrounds();
      sendJson(response, 200, {
        campgrounds: campgrounds.map((campground) => campgroundLicensePayload(campground))
      }, corsHeaders);
      return;
    }

    const campgroundParams = routeMatches(pathname, "/campgrounds/:campCode/license");
    if (request.method === "GET" && campgroundParams) {
      const [campCode] = campgroundParams;
      const campground = await findCampground(campCode);
      if (!campground) {
        sendJson(response, 404, { error: `No campground record found for ${campCode}.` }, corsHeaders);
        return;
      }
      sendJson(response, 200, campgroundLicensePayload(campground), corsHeaders);
      return;
    }

    if (request.method === "GET" && pathname === "/billing/checkout-link") {
      const campCode = sanitizeField(searchParams.get("campCode"));
      const tier = sanitizeField(searchParams.get("tier"), "Starter");
      const interval = sanitizeField(searchParams.get("interval"), "Monthly");
      if (!campCode) {
        sendJson(response, 400, { error: "campCode is required." }, corsHeaders);
        return;
      }
      sendJson(response, 200, {
        campCode,
        checkoutURL: buildBillingCheckoutURL({ campCode, tier, interval })
      }, corsHeaders);
      return;
    }

    if (request.method === "GET" && pathname === "/billing/portal-link") {
      const campCode = sanitizeField(searchParams.get("campCode"));
      if (!campCode) {
        sendJson(response, 400, { error: "campCode is required." }, corsHeaders);
        return;
      }
      const campground = await findCampground(campCode);
      if (!campground) {
        sendJson(response, 404, { error: `No campground record found for ${campCode}.` }, corsHeaders);
        return;
      }
      sendJson(response, 200, {
        campCode,
        billingPortalURL: buildBillingPortalURL(campground)
      }, corsHeaders);
      return;
    }

    if (request.method === "POST" && pathname === "/provisioning/purchase") {
      if (!authorizedSecretMatches(request)) {
        sendJson(response, 401, { error: "Unauthorized provisioning request." }, corsHeaders);
        return;
      }

      const payload = await readJsonBody(request);
      const result = await provisionCampgroundPurchase(payload);
      sendJson(response, 201, {
        ok: true,
        provisioned: result
      }, corsHeaders);
      return;
    }

    if (request.method === "POST" && pathname === "/auth/forgot-password") {
      enforcePasswordResetRateLimit(request);
      const payload = await readJsonBody(request);
      const campgroundCode = sanitizeField(payload.campgroundCode);
      const email = sanitizeField(payload.email).toLowerCase();
      const newPassword = sanitizeField(payload.newPassword);

      if (!campgroundCode || !email || !newPassword) {
        sendJson(response, 400, { error: "campgroundCode, email, and newPassword are required." }, corsHeaders);
        return;
      }

      await sendPasswordResetEmail({ email, newPassword });
      sendJson(response, 200, {
        ok: true,
        campgroundCode,
        email
      }, corsHeaders);
      return;
    }

    if (request.method === "POST" && pathname === "/auth/login") {
      const payload = await readJsonBody(request);

      try {
        const authenticatedAccount = await authenticateAdminAccount({
          email: payload.email,
          password: payload.password,
          campgroundCode: payload.campgroundCode
        });

        sendJson(response, 200, {
          ok: true,
          account: authenticatedAccount
        }, corsHeaders);
      } catch (error) {
        sendJson(response, 401, {
          ok: false,
          error: error instanceof Error ? error.message : "Login failed."
        }, corsHeaders);
      }
      return;
    }

    if (request.method === "POST" && pathname === "/guest-registrations/send-account-invite") {
      const payload = await readJsonBody(request);
      const campgroundCode = sanitizeField(payload.campgroundCode).toUpperCase();
      const campgroundName = sanitizeField(payload.campgroundName);
      const guestEmail = sanitizeField(payload.guestEmail).toLowerCase();
      const guestFirstName = sanitizeField(payload.guestFirstName);
      const camperName = sanitizeField(payload.camperName);
      const camperSiteNumber = sanitizeField(payload.camperSiteNumber);
      const accountCreationLink = sanitizeField(payload.accountCreationLink);

      if (!campgroundCode || !campgroundName || !guestEmail || !guestFirstName || !camperName || !camperSiteNumber || !accountCreationLink) {
        sendJson(response, 400, {
          error: "campgroundCode, campgroundName, guestEmail, guestFirstName, camperName, camperSiteNumber, and accountCreationLink are required."
        }, corsHeaders);
        return;
      }

      await sendGuestAccountInviteEmail({
        guestEmail,
        guestFirstName,
        camperName,
        camperSiteNumber,
        campgroundName,
        accountCreationLink
      });
      sendJson(response, 200, {
        ok: true,
        campgroundCode,
        guestEmail
      }, corsHeaders);
      return;
    }

    if (request.method === "POST" && pathname === "/devices/register") {
      const payload = await readJsonBody(request);
      const campgroundCode = sanitizeField(payload.campgroundCode).toUpperCase();
      const email = sanitizeField(payload.email).toLowerCase();
      const camperName = sanitizeField(payload.camperName);
      const deviceToken = sanitizeField(payload.deviceToken);
      const roleNames = Array.isArray(payload.roleNames)
        ? payload.roleNames.map((value) => sanitizeField(value)).filter(Boolean)
        : [];
      const pushEnabled = payload.pushEnabled !== false;

      if (!campgroundCode || !email || !deviceToken) {
        sendJson(response, 400, { error: "campgroundCode, email, and deviceToken are required." }, corsHeaders);
        return;
      }

      const deviceRegistrations = await loadDeviceRegistrations();
      const existingIndex = deviceRegistrations.findIndex((registration) =>
        sanitizeField(registration.campgroundCode).toUpperCase() === campgroundCode &&
        sanitizeField(registration.email).toLowerCase() === email &&
        sanitizeField(registration.deviceToken) === deviceToken
      );

      const registrationRecord = {
        id: existingIndex >= 0 ? deviceRegistrations[existingIndex].id : crypto.randomUUID(),
        campgroundCode,
        email,
        camperName,
        roleNames,
        deviceToken,
        pushEnabled,
        platform: sanitizeField(payload.platform, "ios"),
        appBundleID: sanitizeField(payload.appBundleID, config.apnsBundleID),
        updatedAt: new Date().toISOString()
      };

      if (existingIndex >= 0) {
        deviceRegistrations[existingIndex] = registrationRecord;
      } else {
        deviceRegistrations.push(registrationRecord);
      }

      await saveDeviceRegistrations(deviceRegistrations);
      sendJson(response, 200, { ok: true, registration: registrationRecord }, corsHeaders);
      return;
    }

    if (request.method === "POST" && pathname === "/devices/unregister") {
      const payload = await readJsonBody(request);
      const campgroundCode = sanitizeField(payload.campgroundCode).toUpperCase();
      const email = sanitizeField(payload.email).toLowerCase();
      const deviceToken = sanitizeField(payload.deviceToken);

      if (!campgroundCode || !email || !deviceToken) {
        sendJson(response, 400, { error: "campgroundCode, email, and deviceToken are required." }, corsHeaders);
        return;
      }

      const deviceRegistrations = await loadDeviceRegistrations();
      const filteredRegistrations = deviceRegistrations.filter((registration) => {
        return !(
          sanitizeField(registration.campgroundCode).toUpperCase() === campgroundCode &&
          sanitizeField(registration.email).toLowerCase() === email &&
          sanitizeField(registration.deviceToken) === deviceToken
        );
      });
      await saveDeviceRegistrations(filteredRegistrations);
      sendJson(response, 200, { ok: true, removed: deviceRegistrations.length - filteredRegistrations.length }, corsHeaders);
      return;
    }

    if (request.method === "POST" && pathname === "/security/challenge") {
      const rawBody = await readRawBody(request);
      verifyEmergencyPushSignature(request, rawBody);
      const payload = parseJsonBuffer(rawBody);

      await verifyEmergencySender(payload);
      const challenge = createEmergencySenderChallenge(payload);
      sendJson(response, 200, {
        ok: true,
        challengeID: challenge.challengeID,
        challenge: challenge.challenge,
        expiresAt: challenge.expiresAt
      }, corsHeaders);
      return;
    }

    if (request.method === "POST" && pathname === "/auth/emergency-sender-token") {
      const rawBody = await readRawBody(request);
      verifyEmergencyPushSignature(request, rawBody);
      const payload = parseJsonBuffer(rawBody);
      const campgroundCode = sanitizeField(payload.campgroundCode).toUpperCase();
      const senderEmail = sanitizeField(payload.senderEmail).toLowerCase();
      const senderName = sanitizeField(payload.senderName);
      const deviceToken = sanitizeField(payload.deviceToken);
      const challengeID = sanitizeField(payload.challengeID);
      const senderRoleNames = Array.isArray(payload.senderRoleNames)
        ? payload.senderRoleNames.map((value) => sanitizeField(value)).filter(Boolean)
        : [];

      if (!campgroundCode || !senderEmail || !deviceToken || !challengeID) {
        sendJson(response, 400, { error: "campgroundCode, senderEmail, deviceToken, and challengeID are required." }, corsHeaders);
        return;
      }

      await verifyRegisteredEmergencySender({
        campgroundCode,
        senderEmail,
        deviceToken,
        senderRoleNames
      });
      const challengeRecord = consumeEmergencySenderChallenge({
        challengeID,
        campgroundCode,
        senderEmail,
        deviceToken
      });
      const deviceTrustResult = validateDeviceTrustEvidence(payload.deviceTrust, challengeRecord);
      const senderToken = issueEmergencySenderToken({
        campgroundCode,
        senderEmail,
        senderName,
        senderRoleNames,
        deviceToken,
        deviceTrustProvider: deviceTrustResult.provider
      });

      sendJson(response, 200, {
        ok: true,
        token: senderToken.token,
        expiresAt: senderToken.expiresAt,
        deviceTrustProvider: deviceTrustResult.provider,
        appleVerificationCompleted: deviceTrustResult.verified
      }, corsHeaders);
      return;
    }

    if (request.method === "POST" && pathname === "/notifications/emergency") {
      const payload = await readJsonBody(request);
      const campgroundCode = sanitizeField(payload.campgroundCode).toUpperCase();
      const title = sanitizeField(payload.title);
      const body = sanitizeField(payload.body);
      const audience = sanitizeField(payload.audience, "Everyone");

      if (!campgroundCode || !title || !body) {
        sendJson(response, 400, { error: "campgroundCode, title, and body are required." }, corsHeaders);
        return;
      }

      const senderClaims = verifyEmergencySenderToken(request);
      await verifyRegisteredEmergencySender({
        campgroundCode: senderClaims.campgroundCode,
        senderEmail: senderClaims.sub,
        deviceToken: senderClaims.deviceToken,
        senderRoleNames: senderClaims.senderRoleNames
      });
      if (sanitizeField(senderClaims.campgroundCode).toUpperCase() !== campgroundCode) {
        sendJson(response, 403, { error: "Emergency sender token is not valid for this campground." }, corsHeaders);
        return;
      }

      const result = await sendEmergencyPushNotification({
        campgroundCode,
        title,
        body,
        audience
      });
      sendJson(response, 200, { ok: true, result }, corsHeaders);
      return;
    }

    const passParams = routeMatches(pathname, "/passes/:campCode/:memberNumber.pkpass");
    if (request.method === "GET" && passParams) {
      const [campCode, memberNumber] = passParams;
      const member = await findMember(campCode, memberNumber);
      const payload = buildPassPayload({
        campCode,
        memberNumber,
        member,
        query: searchParams
      });
      const pkpass = await buildPkPass(payload);
      response.writeHead(200, {
        ...corsHeaders,
        "Content-Type": "application/vnd.apple.pkpass",
        "Content-Disposition": `attachment; filename=\"${campCode}-${memberNumber}.pkpass\"`,
        "Content-Length": pkpass.length,
        "Cache-Control": "no-store"
      });
      response.end(pkpass);
      return;
    }

    sendJson(response, 404, { error: "Not found." }, corsHeaders);
  } catch (error) {
    sendJson(response, 500, {
      error: error.message || "Unexpected server error."
    }, corsHeadersForRequest(request));
  }
});

server.listen(config.port, config.host, () => {
  console.log(`CampVibe wallet backend listening on http://${config.host}:${config.port}`);
});
