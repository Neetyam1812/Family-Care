import { Hono } from "hono";
import { cors } from "hono/cors";
import { Pool } from "pg";
import { attachDatabasePool } from "@neon/functions";
import bcrypt from "bcryptjs";
import { SignJWT, jwtVerify } from "jose";
import crypto from "node:crypto";
import nodemailer from "nodemailer";

const connectionString =
  process.env.HEALTHCARE_DATABASE_URL || process.env.DATABASE_URL;

if (!connectionString) {
  throw new Error("DATABASE_URL / HEALTHCARE_DATABASE_URL is not configured.");
}

const pool = new Pool({
  connectionString,
  max: 5,
  ssl: { rejectUnauthorized: false },
});
attachDatabasePool(pool);

const JWT_SECRET =
  process.env.JWT_SECRET ||
  "9e75e8943b1079b5adf45c84d21526f0f7507e394389e2e63ca5a54ca5a9427d";
const jwtKey = new TextEncoder().encode(JWT_SECRET);
const ACCESS_TOKEN_TTL_SECONDS = 86400; // 24h

type AuthContext = {
  userId: number;
  email: string;
  householdId: number;
  householdName: string;
  householdRole: string;
  linkedMemberId: number | null;
};

let memberAccessSchemaReady = false;
async function ensureMemberAccessSchema() {
  if (memberAccessSchemaReady) return;
  await pool.query(`
    ALTER TABLE users ADD COLUMN IF NOT EXISTS phone VARCHAR(20);
    CREATE UNIQUE INDEX IF NOT EXISTS ux_users_phone ON users(phone) WHERE phone IS NOT NULL;
    ALTER TABLE users ADD COLUMN IF NOT EXISTS status VARCHAR(10) NOT NULL DEFAULT 'ACTIVE';

    ALTER TABLE family_members ADD COLUMN IF NOT EXISTS email VARCHAR(255);
    ALTER TABLE family_members ADD COLUMN IF NOT EXISTS phone VARCHAR(20);
    ALTER TABLE family_members ADD COLUMN IF NOT EXISTS linked_user_id BIGINT REFERENCES users(id) ON DELETE SET NULL;
    ALTER TABLE family_members ADD COLUMN IF NOT EXISTS access_status VARCHAR(10) NOT NULL DEFAULT 'NONE';

    CREATE TABLE IF NOT EXISTS household_invites (
      id BIGSERIAL PRIMARY KEY,
      household_id BIGINT NOT NULL,
      family_member_id BIGINT NOT NULL REFERENCES family_members(id) ON DELETE CASCADE,
      invited_by BIGINT NOT NULL REFERENCES users(id),
      email VARCHAR(255),
      phone VARCHAR(20),
      code_hash VARCHAR(255) NOT NULL,
      attempts INT NOT NULL DEFAULT 0,
      expires_at TIMESTAMPTZ NOT NULL,
      used_at TIMESTAMPTZ,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    );

    CREATE TABLE IF NOT EXISTS user_devices (
      id BIGSERIAL PRIMARY KEY,
      user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      fcm_token TEXT NOT NULL UNIQUE,
      platform VARCHAR(10),
      updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
    );
  `);
  memberAccessSchemaReady = true;
}

function normalizePhoneE164(raw?: string | null): string | null {
  if (!raw) return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;
  const digits = trimmed.replace(/\D/g, "");
  if (digits.length < 7 || digits.length > 15) return null;
  return `+${digits}`;
}

function isAdminRole(role?: string | null): boolean {
  const r = normalizeRole(role);
  return r === "FAMILY_ADMIN" || r === "CAREGIVER";
}

async function sendInviteEmail(toEmail: string, memberName: string, code: string) {
  const smtpUser = (process.env.SMTP_USER || "").trim();
  const smtpPass = (process.env.SMTP_PASS || "").trim();
  if (!smtpUser || !smtpPass || !toEmail) return false;
  try {
    const transporter = nodemailer.createTransport({
      host: process.env.SMTP_HOST || "smtp.gmail.com",
      port: Number(process.env.SMTP_PORT || 587),
      secure: false,
      auth: { user: smtpUser, pass: smtpPass },
    });
    await transporter.sendMail({
      from: `"FamilyCare" <${smtpUser}>`,
      to: toEmail,
      subject: "Your FamilyCare Invite Code",
      text: `Hi ${memberName || "there"},\n\nYou have been invited to FamilyCare.\nYour 6-digit activation code is: ${code}\n\nThis code expires in 72 hours.`,
    });
    return true;
  } catch (e) {
    console.warn("Invite email send skipped/failed:", e);
    return false;
  }
}

async function sendFcmDataToUsers(userIds: number[], data: Record<string, string>) {
  const fcmKey = (process.env.FCM_SERVER_KEY || "").trim();
  if (!fcmKey || userIds.length === 0) return;
  try {
    const uniqueIds = Array.from(new Set(userIds.filter((n) => Number.isFinite(n) && n > 0)));
    if (uniqueIds.length === 0) return;
    const tokRes = await pool.query(
      "SELECT fcm_token FROM user_devices WHERE user_id = ANY($1::bigint[])",
      [uniqueIds]
    );
    const tokens = tokRes.rows.map((r) => String(r.fcm_token)).filter(Boolean);
    if (tokens.length === 0) return;
    await fetch("https://fcm.googleapis.com/fcm/send", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `key=${fcmKey}`,
      },
      body: JSON.stringify({
        registration_ids: tokens,
        priority: "high",
        data,
      }),
    });
  } catch (e) {
    console.warn("FCM dispatch skipped/failed:", e);
  }
}

async function getHouseholdAdminUserIds(householdId: number): Promise<number[]> {
  const res = await pool.query(
    `SELECT user_id FROM household_members
     WHERE household_id = $1 AND status = 'ACTIVE' AND UPPER(role) IN ('FAMILY_ADMIN', 'ADMIN')`,
    [householdId]
  );
  return res.rows.map((r) => Number(r.user_id));
}

function normalizeRole(role?: string | null): string {
  if (!role) return "FAMILY_ADMIN";
  const u = role.trim().toUpperCase();
  if (u === "CAREGIVER") return "CAREGIVER";
  if (u === "FAMILY_MEMBER" || u === "MEMBER") return "FAMILY_MEMBER";
  return "FAMILY_ADMIN";
}

function sha256Hex(raw: string): string {
  return crypto.createHash("sha256").update(raw, "utf8").digest("hex");
}

async function signAccessToken(user: {
  id: number;
  email: string;
}): Promise<string> {
  return new SignJWT({
    userId: user.id,
    role: "ROLE_USER",
  })
    .setProtectedHeader({ alg: "HS256" })
    .setIssuer("healthcare-familycare")
    .setSubject(user.email)
    .setIssuedAt()
    .setExpirationTime(`${ACCESS_TOKEN_TTL_SECONDS}s`)
    .sign(jwtKey);
}

async function issueSession(user: {
  id: number;
  email: string;
  full_name: string;
  role: string | null;
}) {
  const accessToken = await signAccessToken(user);
  const rawRefresh = crypto.randomBytes(32).toString("base64url");
  const tokenHash = sha256Hex(rawRefresh);
  const expiresAt = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000);

  await Promise.all([
    pool.query("UPDATE users SET last_login_at = NOW() WHERE id = $1", [user.id]),
    pool.query(
      `INSERT INTO refresh_tokens (user_id, token_hash, expires_at, revoked, created_at)
       VALUES ($1, $2, $3, false, NOW())`,
      [user.id, tokenHash, expiresAt]
    ),
  ]);

  return {
    accessToken,
    refreshToken: rawRefresh,
    tokenType: "Bearer",
    expiresIn: ACCESS_TOKEN_TTL_SECONDS,
    userId: String(user.id),
    email: user.email,
    fullName: user.full_name || "",
    role: user.role || "FAMILY_ADMIN",
  };
}

async function resolveAuth(authHeader?: string): Promise<AuthContext | null> {
  if (!authHeader || !authHeader.startsWith("Bearer ")) return null;
  const token = authHeader.slice(7).trim();
  if (!token) return null;

  try {
    const { payload } = await jwtVerify(token, jwtKey, {
      issuer: "healthcare-familycare",
    });
    const userId = Number(payload.userId);
    if (!Number.isFinite(userId) || userId <= 0) return null;

    const uRes = await pool.query(
      "SELECT id, email, full_name, role, status, enabled, platform_role FROM users WHERE id = $1",
      [userId]
    );
    if (uRes.rows.length === 0) return null;
    const u = uRes.rows[0];
    if (!u.enabled || u.status !== "ACTIVE" || u.platform_role) return null;

    const hmRes = await pool.query(
      `SELECT hm.household_id, hm.role, h.name AS household_name
       FROM household_members hm
       JOIN households h ON h.id = hm.household_id
       WHERE hm.user_id = $1 AND hm.status = 'ACTIVE'
       ORDER BY hm.id ASC
       LIMIT 1`,
      [userId]
    );

    let householdId = hmRes.rows[0]?.household_id
      ? Number(hmRes.rows[0].household_id)
      : 0;
    let householdName = hmRes.rows[0]?.household_name || `${u.full_name}'s family`;
    let householdRole = hmRes.rows[0]?.role || u.role || "FAMILY_ADMIN";

    if (!householdId) {
      const hIns = await pool.query(
        "INSERT INTO households (name, created_by, created_at) VALUES ($1, $2, NOW()) RETURNING id, name",
        [householdName, userId]
      );
      householdId = Number(hIns.rows[0].id);
      householdName = hIns.rows[0].name;
      await pool.query(
        `INSERT INTO household_members (household_id, user_id, role, status, joined_at)
         VALUES ($1, $2, $3, 'ACTIVE', NOW())`,
        [householdId, userId, householdRole]
      );
    }

    await ensureMemberAccessSchema();
    const fmLinkRes = await pool.query(
      "SELECT id FROM family_members WHERE linked_user_id = $1 AND household_id = $2 ORDER BY id ASC LIMIT 1",
      [userId, householdId]
    );
    const linkedMemberId = fmLinkRes.rows[0]?.id ? Number(fmLinkRes.rows[0].id) : null;

    return {
      userId,
      email: u.email,
      householdId,
      householdName,
      householdRole,
      linkedMemberId,
    };
  } catch {
    return null;
  }
}

const app = new Hono();

app.use("*", cors());

app.get("/api/health", async (c) => {
  try {
    await pool.query("SELECT 1");
    return c.json({ status: "UP", database: "HealthCare", runtime: "neon-functions" });
  } catch (err: any) {
    return c.json({ status: "DOWN", error: err?.message }, 500);
  }
});

// ============================================================================
// AUTH ENDPOINTS
// ============================================================================

app.post("/api/auth/login", async (c) => {
  await ensureMemberAccessSchema();
  const body = await c.req.json().catch(() => ({}));
  const rawIdentifier = String(body?.identifier || body?.email || "").trim();
  const password = String(body?.password || "");

  if (!rawIdentifier || !password) {
    return c.json({ error: "Email or mobile number and password are required." }, 400);
  }

  let res;
  if (rawIdentifier.includes("@")) {
    res = await pool.query(
      "SELECT id, email, full_name, password, role, status, enabled, platform_role FROM users WHERE LOWER(email) = $1 LIMIT 1",
      [rawIdentifier.toLowerCase()]
    );
  } else {
    const normalizedPhone = normalizePhoneE164(rawIdentifier);
    res = await pool.query(
      `SELECT id, email, full_name, password, role, status, enabled, platform_role
       FROM users
       WHERE ($1::text IS NOT NULL AND (phone = $1 OR phone_number = $1))
          OR LOWER(email) = $2
       LIMIT 1`,
      [normalizedPhone, rawIdentifier.toLowerCase()]
    );
  }

  if (res.rows.length === 0) {
    return c.json({ error: "Invalid credentials." }, 401);
  }

  const user = res.rows[0];
  if (user.platform_role) {
    return c.json(
      { error: "Staff accounts must sign in through the web admin portal." },
      403
    );
  }
  if (!user.enabled) {
    return c.json(
      { error: "Account is disabled. Please contact support." },
      403
    );
  }
  if (user.status === "INVITED") {
    return c.json(
      {
        error: "ACCOUNT_NOT_ACTIVATED",
        message: "Your account is not activated yet. Please activate using your invite code.",
      },
      403
    );
  }
  if (user.status !== "ACTIVE") {
    return c.json(
      { error: "Account is suspended. Please contact support." },
      403
    );
  }

  const valid = await bcrypt.compare(password, user.password);
  if (!valid) {
    return c.json({ error: "Invalid email/mobile or password." }, 401);
  }

  const session = await issueSession(user);
  return c.json(session, 200);
});

async function findActiveInviteByIdentifier(rawIdentifier: string) {
  const trimmed = rawIdentifier.trim();
  if (!trimmed) return null;
  const isEmail = trimmed.includes("@");
  const normalizedPhone = isEmail ? null : normalizePhoneE164(trimmed);
  const res = await pool.query(
    `SELECT hi.*, fm.full_name AS member_name, fm.access_status, fm.linked_user_id, u.status AS user_status
     FROM household_invites hi
     JOIN family_members fm ON fm.id = hi.family_member_id
     LEFT JOIN users u ON u.id = fm.linked_user_id
     WHERE (
       ($1::boolean = true AND LOWER(COALESCE(hi.email, fm.email, '')) = $2)
       OR ($1::boolean = false AND $3::text IS NOT NULL AND (hi.phone = $3 OR fm.phone = $3))
     )
     ORDER BY hi.id DESC
     LIMIT 1`,
    [isEmail, trimmed.toLowerCase(), normalizedPhone]
  );
  return res.rows[0] || null;
}

app.post("/api/auth/invite/start", async (c) => {
  await ensureMemberAccessSchema();
  const body = await c.req.json().catch(() => ({}));
  const identifier = String(body?.identifier || "").trim();
  if (!identifier) {
    return c.json({ error: "Email or mobile number is required." }, 400);
  }

  const inv = await findActiveInviteByIdentifier(identifier);
  if (!inv) {
    return c.json({ error: "INVITE_NOT_FOUND", message: "No invitation found for this email or mobile number." }, 404);
  }
  if (inv.access_status === "ACTIVE" || inv.user_status === "ACTIVE") {
    return c.json({ error: "ALREADY_ACTIVATED", message: "Account is already activated. Please sign in." }, 409);
  }
  if (inv.used_at != null || new Date(inv.expires_at).getTime() < Date.now()) {
    return c.json({ error: "INVITE_EXPIRED", message: "Invite has expired. Ask your family admin to resend the invite." }, 410);
  }

  // If identifier is email, send a fresh 6-digit OTP to email; if phone (no SMS provider configured), keep existing admin code
  if (identifier.includes("@") && inv.email) {
    const code = String(crypto.randomInt(100000, 1000000));
    const codeHash = await bcrypt.hash(code, 10);
    await pool.query(
      "UPDATE household_invites SET code_hash = $1, attempts = 0, expires_at = NOW() + INTERVAL '72 hours' WHERE id = $2",
      [codeHash, inv.id]
    );
    await sendInviteEmail(inv.email, inv.member_name, code);
    return c.json({
      sent: true,
      channel: "EMAIL",
      message: "A 6-digit activation code has been sent to your email.",
    });
  }

  return c.json({
    sent: true,
    channel: "INVITE_CODE",
    message: "Enter the 6-digit invite code shared by your family admin.",
  });
});

app.post("/api/auth/invite/verify", async (c) => {
  await ensureMemberAccessSchema();
  const body = await c.req.json().catch(() => ({}));
  const identifier = String(body?.identifier || "").trim();
  const code = String(body?.code || "").trim();
  if (!identifier || !code) {
    return c.json({ error: "Identifier and 6-digit code are required." }, 400);
  }

  const inv = await findActiveInviteByIdentifier(identifier);
  if (!inv) {
    return c.json({ error: "INVITE_NOT_FOUND", message: "No invitation found." }, 404);
  }
  if (inv.access_status === "ACTIVE" || inv.user_status === "ACTIVE") {
    return c.json({ error: "ALREADY_ACTIVATED", message: "Account is already activated. Please sign in." }, 409);
  }
  if (inv.used_at != null || new Date(inv.expires_at).getTime() < Date.now()) {
    return c.json({ error: "INVITE_EXPIRED", message: "Invite has expired. Ask your family admin to resend." }, 410);
  }
  if (Number(inv.attempts || 0) >= 5) {
    return c.json({ error: "TOO_MANY_ATTEMPTS", message: "Maximum verification attempts reached. Ask admin to resend invite." }, 429);
  }

  const ok = await bcrypt.compare(code, inv.code_hash);
  if (!ok) {
    await pool.query("UPDATE household_invites SET attempts = attempts + 1 WHERE id = $1", [inv.id]);
    return c.json({ error: "INVALID_CODE", message: "Invalid 6-digit invite code." }, 400);
  }

  return c.json({ verified: true, memberName: inv.member_name });
});

app.post("/api/auth/invite/complete", async (c) => {
  await ensureMemberAccessSchema();
  const body = await c.req.json().catch(() => ({}));
  const identifier = String(body?.identifier || "").trim();
  const code = String(body?.code || "").trim();
  const password = String(body?.password || "");
  if (!identifier || !code || password.length < 8) {
    return c.json({ error: "Identifier, code, and password (min 8 chars) are required." }, 400);
  }

  const inv = await findActiveInviteByIdentifier(identifier);
  if (!inv) {
    return c.json({ error: "INVITE_NOT_FOUND", message: "No invitation found." }, 404);
  }
  if (inv.access_status === "ACTIVE" || inv.user_status === "ACTIVE") {
    return c.json({ error: "ALREADY_ACTIVATED", message: "Account is already activated. Please sign in." }, 409);
  }
  if (inv.used_at != null || new Date(inv.expires_at).getTime() < Date.now()) {
    return c.json({ error: "INVITE_EXPIRED", message: "Invite has expired." }, 410);
  }
  if (Number(inv.attempts || 0) >= 5) {
    return c.json({ error: "TOO_MANY_ATTEMPTS", message: "Maximum attempts reached." }, 429);
  }

  const ok = await bcrypt.compare(code, inv.code_hash);
  if (!ok) {
    await pool.query("UPDATE household_invites SET attempts = attempts + 1 WHERE id = $1", [inv.id]);
    return c.json({ error: "INVALID_CODE", message: "Invalid 6-digit invite code." }, 400);
  }

  const passwordHash = await bcrypt.hash(password, 10);
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    await client.query(
      "UPDATE users SET password = $1, status = 'ACTIVE', enabled = true WHERE id = $2",
      [passwordHash, inv.linked_user_id]
    );
    await client.query(
      "UPDATE family_members SET access_status = 'ACTIVE', updated_at = NOW() WHERE id = $1",
      [inv.family_member_id]
    );
    await client.query(
      "UPDATE household_invites SET used_at = NOW() WHERE id = $1",
      [inv.id]
    );
    await client.query("COMMIT");
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  } finally {
    client.release();
  }

  const uRes = await pool.query(
    "SELECT id, email, full_name, role FROM users WHERE id = $1",
    [inv.linked_user_id]
  );
  const session = await issueSession(uRes.rows[0]);
  return c.json(session, 200);
});

app.post("/api/auth/register", async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const fullName = String(body?.fullName || "").trim();
  const email = String(body?.email || "").trim().toLowerCase();
  const phone = body?.phone ? String(body.phone).trim() : null;
  const password = String(body?.password || "");
  const role = normalizeRole(body?.role);

  const fieldErrors: Record<string, string> = {};
  if (fullName.length < 2 || fullName.length > 100) {
    fieldErrors.fullName = "Full name must be between 2 and 100 characters.";
  }
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    fieldErrors.email = "Please enter a valid email address.";
  }
  if (phone && phone.length > 20) {
    fieldErrors.phone = "Phone number must be at most 20 characters.";
  }
  if (password.length < 8 || !/[A-Z]/.test(password) || !/[0-9]/.test(password)) {
    fieldErrors.password =
      "Password must be at least 8 characters long and contain at least one uppercase letter and one digit.";
  }

  if (Object.keys(fieldErrors).length > 0) {
    return c.json(
      { error: "validation_error", message: "Validation failed.", fieldErrors },
      422
    );
  }

  const existing = await pool.query(
    "SELECT id FROM users WHERE LOWER(email) = $1 LIMIT 1",
    [email]
  );
  if (existing.rows.length > 0) {
    return c.json(
      {
        error: "email_exists",
        message: "An account with this email address already exists.",
        fieldErrors: {
          email: "An account with this email address already exists.",
        },
      },
      409
    );
  }

  const hashed = await bcrypt.hash(password, 10);
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const uIns = await client.query(
      `INSERT INTO users (
        full_name, email, phone_number, password, role, platform_role,
        status, enabled, email_verified, auth_provider, must_change_password,
        created_at, updated_at
      ) VALUES ($1, $2, $3, $4, $5, NULL, 'ACTIVE', true, true, 'LOCAL', false, NOW(), NOW())
      RETURNING id, email, full_name, role`,
      [fullName, email, phone, hashed, role]
    );
    const createdUser = uIns.rows[0];

    const hIns = await client.query(
      "INSERT INTO households (name, created_by, created_at) VALUES ($1, $2, NOW()) RETURNING id",
      [`${fullName}'s family`, createdUser.id]
    );
    await client.query(
      `INSERT INTO household_members (household_id, user_id, role, status, joined_at)
       VALUES ($1, $2, $3, 'ACTIVE', NOW())`,
      [hIns.rows[0].id, createdUser.id, role]
    );
    await client.query("COMMIT");

    const session = await issueSession(createdUser);
    return c.json(session, 201);
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  } finally {
    client.release();
  }
});

app.post("/api/auth/refresh", async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const rawRefresh = String(body?.refreshToken || "").trim();
  if (!rawRefresh) {
    return c.json({ error: "refreshToken is required." }, 400);
  }

  const hash = sha256Hex(rawRefresh);
  const res = await pool.query(
    `SELECT rt.id AS rt_id, rt.expires_at, rt.revoked, u.id, u.email, u.full_name, u.role, u.status, u.enabled
     FROM refresh_tokens rt
     JOIN users u ON u.id = rt.user_id
     WHERE rt.token_hash = $1 LIMIT 1`,
    [hash]
  );

  if (res.rows.length === 0) {
    return c.json({ error: "Invalid refresh token." }, 401);
  }
  const row = res.rows[0];
  if (row.revoked || new Date(row.expires_at) < new Date() || !row.enabled || row.status !== "ACTIVE") {
    return c.json({ error: "Refresh token expired or revoked." }, 401);
  }

  await pool.query("UPDATE refresh_tokens SET revoked = true WHERE id = $1", [row.rt_id]);
  const session = await issueSession(row);
  return c.json(session, 200);
});

app.post("/api/auth/logout", async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const rawRefresh = String(body?.refreshToken || "").trim();
  if (rawRefresh) {
    await pool.query("UPDATE refresh_tokens SET revoked = true WHERE token_hash = $1", [
      sha256Hex(rawRefresh),
    ]);
  }
  return c.json({ message: "Logged out." }, 200);
});

app.post("/api/auth/password/forgot", async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const email = String(body?.email || "").trim().toLowerCase();

  if (email) {
    const uRes = await pool.query(
      "SELECT id, email, full_name, status, enabled, platform_role FROM users WHERE LOWER(email) = $1 LIMIT 1",
      [email]
    );
    if (uRes.rows.length > 0) {
      const u = uRes.rows[0];
      if (u.enabled && u.status === "ACTIVE" && !u.platform_role) {
        const otp = String(crypto.randomInt(100000, 1000000));
        const codeHash = sha256Hex(otp);

        await pool.query(
          "UPDATE password_reset_tokens SET used = true WHERE user_id = $1 AND used = false",
          [u.id]
        );
        await pool.query(
          `INSERT INTO password_reset_tokens (user_id, code_hash, expires_at, attempts, verified, used, created_at)
           VALUES ($1, $2, NOW() + INTERVAL '15 minutes', 0, false, false, NOW())`,
          [u.id, codeHash]
        );

        const smtpUser = process.env.SMTP_USER;
        const smtpPass = process.env.SMTP_PASS;
        if (smtpUser && smtpPass) {
          try {
            const transporter = nodemailer.createTransport({
              host: "smtp.gmail.com",
              port: 465,
              secure: true,
              auth: { user: smtpUser, pass: smtpPass },
              connectionTimeout: 5000,
              greetingTimeout: 5000,
              socketTimeout: 8000,
            });
            await transporter.sendMail({
              from: `"FamilyCare Security" <${smtpUser}>`,
              to: u.email,
              subject: "FamilyCare Password Reset Verification Code",
              text: `Hello ${u.full_name || "User"},\n\nYour 6-digit FamilyCare password reset code is: ${otp}\n\nThis code expires in 15 minutes. If you did not request this, please ignore this email.`,
              html: `<div style="font-family:sans-serif;max-width:480px;margin:auto;padding:24px;border:1px solid #e2e8f0;border-radius:12px;">
                <h2 style="color:#2563EB;margin-top:0;">FamilyCare Password Reset</h2>
                <p>Hello ${u.full_name || "User"},</p>
                <p>Use this 6-digit verification code to reset your password:</p>
                <div style="font-size:32px;font-weight:bold;letter-spacing:6px;color:#0F172A;background:#F1F5F9;padding:16px;text-align:center;border-radius:8px;margin:16px 0;">${otp}</div>
                <p style="color:#64748B;font-size:13px;">This code expires in 15 minutes.</p>
              </div>`,
            });
          } catch (mailErr: any) {
            console.error("SMTP send error:", mailErr?.message || mailErr);
            return c.json(
              {
                error: "email_delivery_failed",
                message: `Could not send verification email: ${mailErr?.message || "SMTP error"}`,
              },
              502
            );
          }
        }
      }
    }
  }

  return c.json(
    { message: "If an account exists for this email, a verification code has been sent." },
    202
  );
});

app.post("/api/auth/password/verify", async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const email = String(body?.email || "").trim().toLowerCase();
  const code = String(body?.code || "").trim();

  const fieldErrors: Record<string, string> = {};
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    fieldErrors.email = "Please enter a valid email address.";
  }
  if (!code) {
    fieldErrors.code = "Verification code is required.";
  }
  if (Object.keys(fieldErrors).length > 0) {
    return c.json(
      { error: "validation_error", message: "Validation failed.", fieldErrors },
      422
    );
  }

  const uRes = await pool.query(
    "SELECT id, email FROM users WHERE LOWER(email) = $1 AND enabled = true AND status = 'ACTIVE' LIMIT 1",
    [email]
  );
  if (uRes.rows.length === 0) {
    return c.json(
      {
        error: "invalid_code",
        message: "Invalid or expired verification code.",
        fieldErrors: { code: "Invalid or expired verification code." },
      },
      422
    );
  }

  const user = uRes.rows[0];
  const tokRes = await pool.query(
    `SELECT * FROM password_reset_tokens
     WHERE user_id = $1 AND used = false AND expires_at > NOW()
     ORDER BY id DESC LIMIT 1`,
    [user.id]
  );

  if (tokRes.rows.length === 0) {
    return c.json(
      {
        error: "invalid_code",
        message: "Invalid or expired verification code.",
        fieldErrors: { code: "Invalid or expired verification code." },
      },
      422
    );
  }

  const tok = tokRes.rows[0];
  if (Number(tok.attempts) >= 5) {
    return c.json(
      { error: "rate_limited", message: "Too many verification attempts. Please try again later." },
      429
    );
  }

  if (sha256Hex(code) !== tok.code_hash) {
    await pool.query("UPDATE password_reset_tokens SET attempts = attempts + 1 WHERE id = $1", [
      tok.id,
    ]);
    return c.json(
      {
        error: "invalid_code",
        message: "Invalid verification code.",
        fieldErrors: { code: "Invalid verification code." },
      },
      422
    );
  }

  await pool.query("UPDATE password_reset_tokens SET verified = true WHERE id = $1", [tok.id]);

  const resetToken = await new SignJWT({
    purpose: "PASSWORD_RESET",
    userId: Number(user.id),
    tokenId: Number(tok.id),
  })
    .setProtectedHeader({ alg: "HS256" })
    .setIssuer("healthcare-familycare")
    .setSubject(user.email)
    .setIssuedAt()
    .setExpirationTime("15m")
    .sign(jwtKey);

  return c.json({ resetToken, expiresIn: 900 }, 200);
});

app.post("/api/auth/password/reset", async (c) => {
  const body = await c.req.json().catch(() => ({}));
  const resetToken = String(body?.resetToken || "").trim();
  const newPassword = String(body?.newPassword || "");

  const fieldErrors: Record<string, string> = {};
  if (!resetToken) fieldErrors.resetToken = "Reset token is required.";
  if (newPassword.length < 8 || !/[A-Z]/.test(newPassword) || !/[0-9]/.test(newPassword)) {
    fieldErrors.newPassword =
      "Password must be at least 8 characters long and contain at least one uppercase letter and one digit.";
  }
  if (Object.keys(fieldErrors).length > 0) {
    return c.json(
      { error: "validation_error", message: "Validation failed.", fieldErrors },
      422
    );
  }

  try {
    const { payload } = await jwtVerify(resetToken, jwtKey, {
      issuer: "healthcare-familycare",
    });
    if (payload.purpose !== "PASSWORD_RESET") {
      return c.json({ error: "invalid_reset_token", message: "Reset token is invalid or has expired." }, 401);
    }

    const userId = Number(payload.userId);
    const tokenId = Number(payload.tokenId);

    const tokRes = await pool.query(
      "SELECT * FROM password_reset_tokens WHERE id = $1 AND user_id = $2 AND verified = true AND used = false AND expires_at > NOW()",
      [tokenId, userId]
    );
    if (tokRes.rows.length === 0) {
      return c.json({ error: "invalid_reset_token", message: "Reset token is invalid or has expired." }, 401);
    }

    const hashed = await bcrypt.hash(newPassword, 10);
    await Promise.all([
      pool.query("UPDATE users SET password = $1, updated_at = NOW() WHERE id = $2", [
        hashed,
        userId,
      ]),
      pool.query("UPDATE password_reset_tokens SET used = true WHERE id = $1", [tokenId]),
      pool.query("UPDATE refresh_tokens SET revoked = true WHERE user_id = $1", [userId]),
    ]);

    return c.json({ message: "Password updated successfully." }, 200);
  } catch {
    return c.json({ error: "invalid_reset_token", message: "Reset token is invalid or has expired." }, 401);
  }
});

// ============================================================================
// PROTECTED /api/v1/** ENDPOINTS
// ============================================================================

app.use("/api/v1/*", async (c, next) => {
  const auth = await resolveAuth(c.req.header("Authorization"));
  if (!auth) {
    return c.json({ error: "invalid_token", message: "Authentication required." }, 401);
  }
  c.set("auth" as never, auth as never);
  await next();
});

app.get("/api/v1/me", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const uRes = await pool.query(
    "SELECT id, full_name, email, phone_number, blood_group, created_at FROM users WHERE id = $1",
    [auth.userId]
  );
  const u = uRes.rows[0];
  return c.json({
    id: String(u.id),
    fullName: u.full_name || "",
    email: u.email,
    phone: u.phone_number || null,
    bloodGroup: u.blood_group || "Unknown",
    householdId: String(auth.householdId),
    householdName: auth.householdName,
    householdRole: auth.householdRole,
    familyMemberId: auth.linkedMemberId ? String(auth.linkedMemberId) : null,
    createdAt: u.created_at ? new Date(u.created_at).toISOString() : null,
  });
});

app.post("/api/v1/devices", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureMemberAccessSchema();
  const b = await c.req.json().catch(() => ({}));
  const fcmToken = String(b?.token || "").trim();
  const platform = String(b?.platform || "").trim().toLowerCase().substring(0, 10);
  if (!fcmToken) return c.json({ error: "FCM token is required." }, 400);

  await pool.query(
    `INSERT INTO user_devices (user_id, fcm_token, platform, updated_at)
     VALUES ($1, $2, $3, NOW())
     ON CONFLICT (fcm_token)
     DO UPDATE SET user_id = EXCLUDED.user_id, platform = EXCLUDED.platform, updated_at = NOW()`,
    [auth.userId, fcmToken, platform || null]
  );
  return c.json({ registered: true }, 200);
});

app.delete("/api/v1/devices/:token", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureMemberAccessSchema();
  const fcmToken = decodeURIComponent(c.req.param("token") || "");
  await pool.query("DELETE FROM user_devices WHERE user_id = $1 AND fcm_token = $2", [
    auth.userId,
    fcmToken,
  ]);
  return c.json({ deleted: true }, 200);
});

app.put("/api/v1/me", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const body = await c.req.json().catch(() => ({}));
  const fullName = String(body?.fullName || "").trim();
  const phone = body?.phone ? String(body.phone).trim() : null;

  if (fullName.length < 2 || fullName.length > 100) {
    return c.json(
      {
        error: "validation_error",
        message: "Validation failed.",
        fieldErrors: { fullName: "Full name must be between 2 and 100 characters." },
      },
      422
    );
  }

  await pool.query(
    "UPDATE users SET full_name = $1, phone_number = $2, updated_at = NOW() WHERE id = $3",
    [fullName, phone, auth.userId]
  );

  const uRes = await pool.query(
    "SELECT id, full_name, email, phone_number, blood_group, created_at FROM users WHERE id = $1",
    [auth.userId]
  );
  const u = uRes.rows[0];
  return c.json({
    id: String(u.id),
    fullName: u.full_name || "",
    email: u.email,
    phone: u.phone_number || null,
    bloodGroup: u.blood_group || "Unknown",
    householdId: String(auth.householdId),
    householdName: auth.householdName,
    householdRole: auth.householdRole,
    familyMemberId: auth.linkedMemberId ? String(auth.linkedMemberId) : null,
    createdAt: u.created_at ? new Date(u.created_at).toISOString() : null,
  });
});

app.post("/api/v1/devices", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureMemberAccessSchema();
  const b = await c.req.json().catch(() => ({}));
  const fcmToken = String(b?.token || "").trim();
  const platform = String(b?.platform || "").trim().toLowerCase().substring(0, 10);
  if (!fcmToken) return c.json({ error: "FCM token is required." }, 400);

  await pool.query(
    `INSERT INTO user_devices (user_id, fcm_token, platform, updated_at)
     VALUES ($1, $2, $3, NOW())
     ON CONFLICT (fcm_token)
     DO UPDATE SET user_id = EXCLUDED.user_id, platform = EXCLUDED.platform, updated_at = NOW()`,
    [auth.userId, fcmToken, platform || null]
  );
  return c.json({ registered: true }, 200);
});

app.delete("/api/v1/devices/:token", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureMemberAccessSchema();
  const fcmToken = decodeURIComponent(c.req.param("token") || "");
  await pool.query("DELETE FROM user_devices WHERE user_id = $1 AND fcm_token = $2", [
    auth.userId,
    fcmToken,
  ]);
  return c.json({ deleted: true }, 200);
});

app.post("/api/v1/me/password", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const body = await c.req.json().catch(() => ({}));
  const currentPassword = String(body?.currentPassword || "");
  const newPassword = String(body?.newPassword || "");

  if (!currentPassword || newPassword.length < 8) {
    return c.json({ error: "validation_error", message: "Invalid password payload." }, 422);
  }

  const uRes = await pool.query("SELECT password FROM users WHERE id = $1", [auth.userId]);
  const valid = await bcrypt.compare(currentPassword, uRes.rows[0].password);
  if (!valid) {
    return c.json(
      {
        error: "validation_error",
        message: "Current password is incorrect.",
        fieldErrors: { currentPassword: "Current password is incorrect." },
      },
      422
    );
  }

  const hashed = await bcrypt.hash(newPassword, 10);
  await pool.query("UPDATE users SET password = $1, updated_at = NOW() WHERE id = $2", [
    hashed,
    auth.userId,
  ]);
  await pool.query("UPDATE refresh_tokens SET revoked = true WHERE user_id = $1", [auth.userId]);
  return c.json({ message: "Password updated successfully." });
});

app.get("/api/v1/dashboard", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const [fm, med, apt, vit] = await Promise.all([
    pool.query("SELECT COUNT(*) FROM family_members WHERE household_id = $1", [auth.householdId]),
    pool.query("SELECT COUNT(*) FROM medicines WHERE household_id = $1 AND active = true", [auth.householdId]),
    pool.query("SELECT COUNT(*) FROM appointments WHERE household_id = $1 AND status = 'UPCOMING'", [auth.householdId]),
    pool.query("SELECT COUNT(*) FROM vital_readings WHERE household_id = $1", [auth.householdId]),
  ]);
  return c.json({
    householdId: String(auth.householdId),
    householdName: auth.householdName,
    familyMemberCount: Number(fm.rows[0].count),
    activeMedicineCount: Number(med.rows[0].count),
    upcomingAppointmentCount: Number(apt.rows[0].count),
    vitalReadingCount: Number(vit.rows[0].count),
  });
});

// Family Members
function toFamilyMemberDto(r: any, inviteCode?: string) {
  return {
    id: String(r.id),
    name: r.full_name,
    relation: r.relationship || "Family Member",
    age: r.age ?? 30,
    bloodType: r.blood_type || "Unknown",
    condition: r.chronic_conditions || "None",
    allergies: r.allergies || "None",
    caregiver: r.caregiver || "",
    status: r.status || "Good",
    metric: r.metric || "Stable",
    colorValue: Number(r.color_value || 0xFF3B82F6),
    iconKey: r.icon_key || "person",
    emergencyPhone: r.emergency_phone || "",
    hasTrackerBand: Boolean(r.has_tracker_band),
    email: r.email || null,
    phone: r.phone || null,
    linkedUserId: r.linked_user_id ? String(r.linked_user_id) : null,
    accessStatus: (r.access_status || "NONE").toUpperCase(),
    ...(inviteCode ? { inviteCode } : {}),
  };
}

async function provisionMemberInvite(
  auth: AuthContext,
  memberRow: any,
  rawEmail?: string | null,
  rawPhone?: string | null
): Promise<{ member: any; inviteCode: string }> {
  const email = rawEmail ? rawEmail.trim().toLowerCase() : null;
  const phone = normalizePhoneE164(rawPhone);
  let linkedUserId = memberRow.linked_user_id ? Number(memberRow.linked_user_id) : null;

  if (!linkedUserId) {
    const placeholderEmail = email || `member_${memberRow.id}_${Date.now()}@invite.familycare.local`;
    const unusableHash = await bcrypt.hash(crypto.randomBytes(24).toString("hex"), 10);
    const uIns = await pool.query(
      `INSERT INTO users (full_name, email, phone, password, role, status, enabled, created_at)
       VALUES ($1, $2, $3, $4, 'FAMILY_MEMBER', 'INVITED', true, NOW())
       RETURNING id`,
      [memberRow.full_name || "Family Member", placeholderEmail, phone, unusableHash]
    );
    linkedUserId = Number(uIns.rows[0].id);
    await pool.query(
      `INSERT INTO household_members (household_id, user_id, role, status, joined_at)
       VALUES ($1, $2, 'FAMILY_MEMBER', 'ACTIVE', NOW())`,
      [auth.householdId, linkedUserId]
    );
  } else {
    await pool.query(
      `UPDATE users
       SET email = COALESCE($1, email),
           phone = COALESCE($2, phone)
       WHERE id = $3`,
      [email, phone, linkedUserId]
    );
  }

  const code = String(crypto.randomInt(100000, 1000000));
  const codeHash = await bcrypt.hash(code, 10);
  await pool.query(
    `INSERT INTO household_invites (
      household_id, family_member_id, invited_by, email, phone, code_hash, attempts, expires_at, created_at
    ) VALUES ($1, $2, $3, $4, $5, $6, 0, NOW() + INTERVAL '72 hours', NOW())`,
    [auth.householdId, memberRow.id, auth.userId, email, phone, codeHash]
  );

  const nextStatus = memberRow.access_status === "ACTIVE" ? "ACTIVE" : "INVITED";
  const upd = await pool.query(
    `UPDATE family_members
     SET email = COALESCE($1, email),
         phone = COALESCE($2, phone),
         linked_user_id = $3,
         access_status = $4,
         updated_at = NOW()
     WHERE id = $5
     RETURNING *`,
    [email, phone, linkedUserId, nextStatus, memberRow.id]
  );

  if (email) {
    await sendInviteEmail(email, memberRow.full_name || "Family Member", code);
  }

  return { member: upd.rows[0], inviteCode: code };
}

app.get("/api/v1/family-members", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureMemberAccessSchema();
  const res = await pool.query(
    "SELECT * FROM family_members WHERE household_id = $1 ORDER BY id ASC",
    [auth.householdId]
  );
  return c.json({ items: res.rows.map((r) => toFamilyMemberDto(r)) });
});

app.post("/api/v1/family-members", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can add members." }, 403);
  }
  await ensureMemberAccessSchema();
  const b = await c.req.json().catch(() => ({}));
  const email = b.email ? String(b.email).trim().toLowerCase() : null;
  const phone = normalizePhoneE164(b.phone || b.emergencyPhone);
  const giveAccess = Boolean(b.giveAccess);

  const res = await pool.query(
    `INSERT INTO family_members (
      full_name, relationship, age, blood_type, chronic_conditions, allergies,
      caregiver, status, metric, emergency_phone, has_tracker_band, icon_key,
      color_value, email, phone, access_status, user_id, household_id, created_at, updated_at
    ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,NOW(),NOW())
    RETURNING *`,
    [
      b.name || b.fullName || "Family Member",
      b.relation || b.relationship || "Member",
      b.age ?? 30,
      b.bloodType || "Unknown",
      b.condition || b.chronicConditions || "None",
      b.allergies || "None",
      b.caregiver || "",
      b.status || "Good",
      b.metric || "Stable",
      b.emergencyPhone || phone || "",
      Boolean(b.hasTrackerBand),
      b.iconKey || "person",
      b.colorValue || 0xFF3B82F6,
      email,
      phone,
      giveAccess ? "INVITED" : "NONE",
      auth.userId,
      auth.householdId,
    ]
  );

  let row = res.rows[0];
  let inviteCode: string | undefined;
  if (giveAccess && (email || phone)) {
    const provisioned = await provisionMemberInvite(auth, row, email, phone);
    row = provisioned.member;
    inviteCode = provisioned.inviteCode;
  }
  return c.json(toFamilyMemberDto(row, inviteCode), 201);
});

app.put("/api/v1/family-members/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can edit members." }, 403);
  }
  await ensureMemberAccessSchema();
  const id = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));
  const email = b.email ? String(b.email).trim().toLowerCase() : null;
  const phone = normalizePhoneE164(b.phone);
  const res = await pool.query(
    `UPDATE family_members
     SET full_name = COALESCE(NULLIF($1, ''), full_name),
         relationship = COALESCE(NULLIF($2, ''), relationship),
         age = COALESCE($3, age),
         blood_type = COALESCE(NULLIF($4, ''), blood_type),
         chronic_conditions = COALESCE($5, chronic_conditions),
         allergies = COALESCE($6, allergies),
         caregiver = COALESCE($7, caregiver),
         status = COALESCE(NULLIF($8, ''), status),
         metric = COALESCE(NULLIF($9, ''), metric),
         emergency_phone = COALESCE($10, emergency_phone),
         email = COALESCE($11, email),
         phone = COALESCE($12, phone),
         updated_at = NOW()
     WHERE id = $13 AND household_id = $14
     RETURNING *`,
    [
      String(b.name || b.fullName || "").trim(),
      String(b.relation || b.relationship || "").trim(),
      b.age != null ? Number(b.age) : null,
      String(b.bloodType || "").trim(),
      b.condition ?? b.chronicConditions ?? null,
      b.allergies ?? null,
      b.caregiver ?? null,
      String(b.status || "").trim(),
      String(b.metric || "").trim(),
      b.emergencyPhone ?? null,
      email,
      phone,
      id,
      auth.householdId,
    ]
  );
  if (res.rows.length === 0) return c.json({ error: "Family member not found." }, 404);
  let row = res.rows[0];
  let inviteCode: string | undefined;
  if (b.giveAccess === true && (email || phone || row.email || row.phone)) {
    const provisioned = await provisionMemberInvite(auth, row, email || row.email, phone || row.phone);
    row = provisioned.member;
    inviteCode = provisioned.inviteCode;
  }
  return c.json(toFamilyMemberDto(row, inviteCode));
});

app.post("/api/v1/family-members/:id/invite/resend", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can resend invites." }, 403);
  }
  await ensureMemberAccessSchema();
  const id = Number(c.req.param("id"));
  const res = await pool.query(
    "SELECT * FROM family_members WHERE id = $1 AND household_id = $2",
    [id, auth.householdId]
  );
  if (res.rows.length === 0) return c.json({ error: "Family member not found." }, 404);
  const row = res.rows[0];
  if (!row.email && !row.phone) {
    return c.json({ error: "Member has no email or mobile number." }, 400);
  }
  const provisioned = await provisionMemberInvite(auth, row, row.email, row.phone);
  return c.json(toFamilyMemberDto(provisioned.member, provisioned.inviteCode));
});

app.delete("/api/v1/family-members/:id/access", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can remove app access." }, 403);
  }
  await ensureMemberAccessSchema();
  const id = Number(c.req.param("id"));
  const res = await pool.query(
    "SELECT linked_user_id FROM family_members WHERE id = $1 AND household_id = $2",
    [id, auth.householdId]
  );
  if (res.rows.length === 0) return c.json({ error: "Family member not found." }, 404);
  const linkedUserId = res.rows[0].linked_user_id;
  if (linkedUserId) {
    await pool.query("UPDATE users SET enabled = false, status = 'DISABLED' WHERE id = $1", [linkedUserId]);
    await pool.query("DELETE FROM user_devices WHERE user_id = $1", [linkedUserId]);
  }
  const upd = await pool.query(
    "UPDATE family_members SET access_status = 'NONE', linked_user_id = NULL, updated_at = NOW() WHERE id = $1 RETURNING *",
    [id]
  );
  return c.json(toFamilyMemberDto(upd.rows[0]));
});

app.delete("/api/v1/family-members/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can remove members." }, 403);
  }
  await pool.query("DELETE FROM family_members WHERE id = $1 AND household_id = $2", [
    Number(c.req.param("id")),
    auth.householdId,
  ]);
  return c.json({ deleted: true });
});

// Medicines
let medicineScheduleReady = false;
async function ensureMedicineScheduleSchema() {
  if (medicineScheduleReady) return;
  await pool.query(`
    ALTER TABLE medicines ADD COLUMN IF NOT EXISTS frequency_type VARCHAR(10) NOT NULL DEFAULT 'DAILY';
    ALTER TABLE medicines ADD COLUMN IF NOT EXISTS start_date DATE;
    ALTER TABLE medicines ADD COLUMN IF NOT EXISTS end_date DATE;
    ALTER TABLE medicines ADD COLUMN IF NOT EXISTS duration_days INT;
    ALTER TABLE medicines ADD COLUMN IF NOT EXISTS week_days VARCHAR(20);
    ALTER TABLE medicines ADD COLUMN IF NOT EXISTS month_day INT;
    ALTER TABLE medicines ADD COLUMN IF NOT EXISTS custom_interval_days INT;
    ALTER TABLE medicines ADD COLUMN IF NOT EXISTS custom_dates TEXT;
    CREATE TABLE IF NOT EXISTS medicine_dose_logs (
      id BIGSERIAL PRIMARY KEY,
      medicine_id BIGINT NOT NULL REFERENCES medicines(id) ON DELETE CASCADE,
      user_id BIGINT NOT NULL,
      family_member_id BIGINT,
      scheduled_at TIMESTAMPTZ NOT NULL,
      action VARCHAR(12) NOT NULL CHECK (action IN ('COMPLETED','SNOOZED','MISSED')),
      action_at TIMESTAMPTZ NOT NULL DEFAULT now(),
      snooze_count INT NOT NULL DEFAULT 0,
      created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    );
    CREATE INDEX IF NOT EXISTS idx_dose_logs_medicine ON medicine_dose_logs(medicine_id, scheduled_at);
  `);
  medicineScheduleReady = true;
}

function parseWeekDaysField(val: unknown): number[] {
  if (Array.isArray(val)) {
    return val.map((x) => Number(x)).filter((n) => Number.isInteger(n) && n >= 1 && n <= 7);
  }
  if (typeof val === "string" && val.trim().length > 0) {
    return val
      .split(",")
      .map((s) => Number(s.trim()))
      .filter((n) => Number.isInteger(n) && n >= 1 && n <= 7);
  }
  return [];
}

function parseCustomDatesField(val: unknown): string[] {
  if (Array.isArray(val)) {
    return val.map((x) => String(x).trim()).filter((s) => s.length > 0);
  }
  if (typeof val === "string" && val.trim().length > 0) {
    return val
      .split(",")
      .map((s) => s.trim())
      .filter((s) => s.length > 0);
  }
  return [];
}

function formatDateOnly(val: unknown): string | null {
  if (!val) return null;
  if (val instanceof Date) return val.toISOString().substring(0, 10);
  const s = String(val).trim();
  return s.length >= 10 ? s.substring(0, 10) : null;
}

function toMedicineDto(r: any) {
  return {
    id: String(r.id),
    name: r.name,
    dosage: r.dosage || "",
    timeOfDay: r.time_of_day || "08:00 AM",
    stockCount: r.stock_count ?? 0,
    lowStockThreshold: r.low_stock_threshold ?? 5,
    active: Boolean(r.active),
    takenToday: Boolean(r.taken_today),
    familyMemberId: r.family_member_id ? String(r.family_member_id) : null,
    memberName: r.member_name || "Self / Family",
    frequencyType: (r.frequency_type || "DAILY").toUpperCase(),
    startDate: formatDateOnly(r.start_date),
    endDate: formatDateOnly(r.end_date),
    durationDays: r.duration_days != null ? Number(r.duration_days) : null,
    weekDays: parseWeekDaysField(r.week_days),
    monthDay: r.month_day != null ? Number(r.month_day) : null,
    customIntervalDays: r.custom_interval_days != null ? Number(r.custom_interval_days) : null,
    customDates: parseCustomDatesField(r.custom_dates),
  };
}

app.get("/api/v1/medicines", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureMedicineScheduleSchema();
  const isMember = normalizeRole(auth.householdRole) === "FAMILY_MEMBER";
  const res = isMember
    ? await pool.query(
        `SELECT m.*, fm.full_name AS member_name,
                EXISTS (
                  SELECT 1 FROM medicine_logs ml
                  WHERE ml.medicine_id = m.id AND ml.taken_at::date = CURRENT_DATE
                ) AS taken_today
         FROM medicines m
         LEFT JOIN family_members fm ON fm.id = m.family_member_id
         WHERE m.household_id = $1 AND m.family_member_id = $2
         ORDER BY m.id DESC`,
        [auth.householdId, auth.linkedMemberId ?? -1]
      )
    : await pool.query(
        `SELECT m.*, fm.full_name AS member_name,
                EXISTS (
                  SELECT 1 FROM medicine_logs ml
                  WHERE ml.medicine_id = m.id AND ml.taken_at::date = CURRENT_DATE
                ) AS taken_today
         FROM medicines m
         LEFT JOIN family_members fm ON fm.id = m.family_member_id
         WHERE m.household_id = $1
         ORDER BY m.id DESC`,
        [auth.householdId]
      );
  return c.json({ items: res.rows.map(toMedicineDto) });
});

async function notifyMedicineTargets(householdId: number, familyMemberId: number | null, type: string) {
  const targets = await getHouseholdAdminUserIds(householdId);
  if (familyMemberId) {
    const fmRes = await pool.query(
      "SELECT linked_user_id FROM family_members WHERE id = $1 AND household_id = $2",
      [familyMemberId, householdId]
    );
    const linked = fmRes.rows[0]?.linked_user_id ? Number(fmRes.rows[0].linked_user_id) : null;
    if (linked) targets.push(linked);
  }
  await sendFcmDataToUsers(targets, { type });
}

app.post("/api/v1/medicines", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can add medicines." }, 403);
  }
  await ensureMedicineScheduleSchema();
  const b = await c.req.json().catch(() => ({}));
  const familyMemberId = b.familyMemberId ? Number(b.familyMemberId) : null;
  const frequencyType = String(b.frequencyType || "DAILY").trim().toUpperCase();
  const startDate = formatDateOnly(b.startDate);
  const endDate = formatDateOnly(b.endDate);
  const durationDays = b.durationDays != null ? Number(b.durationDays) : null;
  const weekDaysArr = parseWeekDaysField(b.weekDays);
  const weekDaysStr = weekDaysArr.length > 0 ? weekDaysArr.join(",") : null;
  const monthDay = b.monthDay != null ? Number(b.monthDay) : null;
  const customIntervalDays = b.customIntervalDays != null ? Number(b.customIntervalDays) : null;
  const customDatesArr = parseCustomDatesField(b.customDates);
  const customDatesStr = customDatesArr.length > 0 ? customDatesArr.join(",") : null;

  const res = await pool.query(
    `INSERT INTO medicines (
      name, dosage, time_of_day, stock_count, low_stock_threshold, active,
      family_member_id, user_id, household_id,
      frequency_type, start_date, end_date, duration_days, week_days, month_day, custom_interval_days, custom_dates,
      created_at, updated_at
    ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,NOW(),NOW()) RETURNING *`,
    [
      b.name || "Medicine",
      b.dosage || "",
      b.timeOfDay || "08:00 AM",
      b.stockCount ?? 30,
      b.lowStockThreshold ?? 5,
      b.active ?? true,
      familyMemberId,
      auth.userId,
      auth.householdId,
      frequencyType,
      startDate,
      endDate,
      durationDays,
      weekDaysStr,
      monthDay,
      customIntervalDays,
      customDatesStr,
    ]
  );
  const r = res.rows[0];
  let memberName = "Self / Family";
  if (familyMemberId) {
    const fmRes = await pool.query(
      "SELECT full_name FROM family_members WHERE id = $1 AND household_id = $2",
      [familyMemberId, auth.householdId]
    );
    if (fmRes.rows[0]?.full_name) memberName = fmRes.rows[0].full_name;
  }
  await notifyMedicineTargets(auth.householdId, familyMemberId, "medicines_changed");
  return c.json(toMedicineDto({ ...r, member_name: memberName, taken_today: false }), 201);
});

app.post("/api/v1/medicines/:id/take", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const id = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));
  const taken = b.taken !== false;

  const checkRes = await pool.query(
    "SELECT id, family_member_id FROM medicines WHERE id = $1 AND household_id = $2",
    [id, auth.householdId]
  );
  if (checkRes.rows.length === 0) return c.json({ error: "Medicine not found." }, 404);
  if (
    normalizeRole(auth.householdRole) === "FAMILY_MEMBER" &&
    Number(checkRes.rows[0].family_member_id) !== auth.linkedMemberId
  ) {
    return c.json({ error: "Forbidden for this medicine." }, 403);
  }

  if (taken) {
    await pool.query(
      `INSERT INTO medicine_logs (medicine_id, taken_at)
       SELECT $1, NOW()
       WHERE NOT EXISTS (
         SELECT 1 FROM medicine_logs WHERE medicine_id = $1 AND taken_at::date = CURRENT_DATE
       )`,
      [id]
    );
    await pool.query(
      "UPDATE medicines SET stock_count = GREATEST(0, COALESCE(stock_count, 0) - 1), updated_at = NOW() WHERE id = $1 AND household_id = $2",
      [id, auth.householdId]
    );
  } else {
    await pool.query(
      "DELETE FROM medicine_logs WHERE medicine_id = $1 AND taken_at::date = CURRENT_DATE",
      [id]
    );
  }

  const res = await pool.query(
    `SELECT m.*, fm.full_name AS member_name,
            EXISTS (
              SELECT 1 FROM medicine_logs ml
              WHERE ml.medicine_id = m.id AND ml.taken_at::date = CURRENT_DATE
            ) AS taken_today
     FROM medicines m
     LEFT JOIN family_members fm ON fm.id = m.family_member_id
     WHERE m.id = $1 AND m.household_id = $2`,
    [id, auth.householdId]
  );
  await sendFcmDataToUsers(await getHouseholdAdminUserIds(auth.householdId), { type: "dose_logged" });
  if (res.rows.length === 0) return c.json({ taken });
  return c.json(toMedicineDto(res.rows[0]));
});

app.post("/api/v1/medicines/:id/restock", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can restock medicines." }, 403);
  }
  const id = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));
  const amount = Number(b.amount ?? 30);
  await pool.query(
    "UPDATE medicines SET stock_count = COALESCE(stock_count, 0) + $1, updated_at = NOW() WHERE id = $2 AND household_id = $3",
    [amount, id, auth.householdId]
  );
  const res = await pool.query(
    `SELECT m.*, fm.full_name AS member_name,
            EXISTS (
              SELECT 1 FROM medicine_logs ml
              WHERE ml.medicine_id = m.id AND ml.taken_at::date = CURRENT_DATE
            ) AS taken_today
     FROM medicines m
     LEFT JOIN family_members fm ON fm.id = m.family_member_id
     WHERE m.id = $1 AND m.household_id = $2`,
    [id, auth.householdId]
  );
  if (res.rows.length === 0) return c.json({ restocked: true });
  return c.json(toMedicineDto(res.rows[0]));
});

app.put("/api/v1/medicines/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can update medicines." }, 403);
  }
  const id = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));
  await pool.query(
    `UPDATE medicines
     SET name = COALESCE(NULLIF($1, ''), name),
         dosage = COALESCE($2, dosage),
         time_of_day = COALESCE(NULLIF($3, ''), time_of_day),
         stock_count = COALESCE($4, stock_count),
         updated_at = NOW()
     WHERE id = $5 AND household_id = $6`,
    [
      String(b.name || "").trim(),
      b.dosage !== undefined ? String(b.dosage) : null,
      String(b.timeOfDay || "").trim(),
      b.stockCount != null ? Number(b.stockCount) : null,
      id,
      auth.householdId,
    ]
  );
  const res = await pool.query(
    `SELECT m.*, fm.full_name AS member_name,
            EXISTS (
              SELECT 1 FROM medicine_logs ml
              WHERE ml.medicine_id = m.id AND ml.taken_at::date = CURRENT_DATE
            ) AS taken_today
     FROM medicines m
     LEFT JOIN family_members fm ON fm.id = m.family_member_id
     WHERE m.id = $1 AND m.household_id = $2`,
    [id, auth.householdId]
  );
  if (res.rows.length === 0) return c.json({ error: "Medicine not found." }, 404);
  const fmId = res.rows[0].family_member_id ? Number(res.rows[0].family_member_id) : null;
  await notifyMedicineTargets(auth.householdId, fmId, "medicines_changed");
  return c.json(toMedicineDto(res.rows[0]));
});

app.delete("/api/v1/medicines/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  if (!isAdminRole(auth.householdRole)) {
    return c.json({ error: "Only family admins can delete medicines." }, 403);
  }
  const id = Number(c.req.param("id"));
  const prev = await pool.query(
    "SELECT family_member_id FROM medicines WHERE id = $1 AND household_id = $2",
    [id, auth.householdId]
  );
  await pool.query("DELETE FROM medicines WHERE id = $1 AND household_id = $2", [
    id,
    auth.householdId,
  ]);
  const fmId = prev.rows[0]?.family_member_id ? Number(prev.rows[0].family_member_id) : null;
  await notifyMedicineTargets(auth.householdId, fmId, "medicines_changed");
  return c.json({ deleted: true });
});

app.post("/api/v1/medicines/:id/dose-logs", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureMedicineScheduleSchema();
  const id = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));

  const medRes = await pool.query(
    "SELECT id, family_member_id FROM medicines WHERE id = $1 AND household_id = $2",
    [id, auth.householdId]
  );
  if (medRes.rows.length === 0) {
    return c.json({ error: "Medicine not found." }, 404);
  }
  if (
    normalizeRole(auth.householdRole) === "FAMILY_MEMBER" &&
    Number(medRes.rows[0].family_member_id) !== auth.linkedMemberId
  ) {
    return c.json({ error: "Forbidden for this medicine." }, 403);
  }

  const action = String(b.action || "COMPLETED").trim().toUpperCase();
  if (!["COMPLETED", "SNOOZED", "MISSED"].includes(action)) {
    return c.json({ error: "Invalid dose log action." }, 400);
  }
  const scheduledAt = b.scheduledAt ? new Date(b.scheduledAt) : new Date();
  const snoozeCount = Number.isFinite(Number(b.snoozeCount)) ? Number(b.snoozeCount) : 0;
  const familyMemberId = medRes.rows[0].family_member_id
    ? Number(medRes.rows[0].family_member_id)
    : null;

  const ins = await pool.query(
    `INSERT INTO medicine_dose_logs (
      medicine_id, user_id, family_member_id, scheduled_at, action, action_at, snooze_count, created_at
    ) VALUES ($1, $2, $3, $4, $5, NOW(), $6, NOW()) RETURNING *`,
    [id, auth.userId, familyMemberId, scheduledAt, action, snoozeCount]
  );
  const row = ins.rows[0];
  await sendFcmDataToUsers(await getHouseholdAdminUserIds(auth.householdId), { type: "dose_logged" });
  return c.json({
    id: String(row.id),
    medicineId: String(row.medicine_id),
    scheduledAt: new Date(row.scheduled_at).toISOString(),
    action: row.action,
    actionAt: new Date(row.action_at).toISOString(),
    snoozeCount: Number(row.snooze_count ?? 0),
  }, 201);
});

app.get("/api/v1/medicines/:id/dose-logs", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureMedicineScheduleSchema();
  const id = Number(c.req.param("id"));
  const medRes = await pool.query(
    "SELECT id FROM medicines WHERE id = $1 AND household_id = $2",
    [id, auth.householdId]
  );
  if (medRes.rows.length === 0) {
    return c.json({ error: "Medicine not found." }, 404);
  }
  const res = await pool.query(
    `SELECT * FROM medicine_dose_logs
     WHERE medicine_id = $1
     ORDER BY scheduled_at DESC, id DESC
     LIMIT 100`,
    [id]
  );
  return c.json({
    items: res.rows.map((row) => ({
      id: String(row.id),
      medicineId: String(row.medicine_id),
      scheduledAt: new Date(row.scheduled_at).toISOString(),
      action: row.action,
      actionAt: new Date(row.action_at).toISOString(),
      snoozeCount: Number(row.snooze_count ?? 0),
    })),
  });
});

// Appointments
function toAppointmentDto(r: any) {
  return {
    id: String(r.id),
    doctorName: r.doctor_name,
    specialty: r.specialty || "General",
    dateTime: r.date_time ? new Date(r.date_time).toISOString() : new Date().toISOString(),
    scheduledAt: r.date_time ? new Date(r.date_time).toISOString() : null,
    status: r.status || "UPCOMING",
    notes: r.notes || "",
    clinicAddress: r.notes || "",
    memberTarget: r.member_name || "Family Member",
    familyMemberId: r.family_member_id ? String(r.family_member_id) : null,
  };
}

app.get("/api/v1/appointments", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    `SELECT a.*, fm.full_name AS member_name
     FROM appointments a
     LEFT JOIN family_members fm ON fm.id = a.family_member_id
     WHERE a.household_id = $1
     ORDER BY a.date_time DESC`,
    [auth.householdId]
  );
  return c.json({ items: res.rows.map(toAppointmentDto) });
});

app.post("/api/v1/appointments", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const b = await c.req.json().catch(() => ({}));
  const dt = b.scheduledAt || b.dateTime || new Date().toISOString();
  const familyMemberId = b.familyMemberId ? Number(b.familyMemberId) : null;
  const res = await pool.query(
    `INSERT INTO appointments (doctor_name, specialty, date_time, status, notes, family_member_id, user_id, household_id, created_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,NOW()) RETURNING *`,
    [
      b.doctorName || "Doctor",
      b.specialty || "General",
      new Date(dt),
      b.status || "UPCOMING",
      b.notes || b.clinicAddress || "",
      familyMemberId,
      auth.userId,
      auth.householdId,
    ]
  );
  const r = res.rows[0];
  return c.json(toAppointmentDto(r), 201);
});

app.put("/api/v1/appointments/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const id = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));
  const dt = b.scheduledAt || b.dateTime;
  const res = await pool.query(
    `UPDATE appointments
     SET doctor_name = COALESCE(NULLIF($1, ''), doctor_name),
         specialty = COALESCE(NULLIF($2, ''), specialty),
         date_time = COALESCE($3::timestamp, date_time),
         status = COALESCE(NULLIF($4, ''), status),
         notes = COALESCE($5, notes)
     WHERE id = $6 AND household_id = $7
     RETURNING *`,
    [
      String(b.doctorName || "").trim(),
      String(b.specialty || "").trim(),
      dt ? new Date(dt) : null,
      String(b.status || "").trim(),
      b.notes ?? b.clinicAddress ?? null,
      id,
      auth.householdId,
    ]
  );
  if (res.rows.length === 0) return c.json({ error: "Appointment not found." }, 404);
  return c.json(toAppointmentDto(res.rows[0]));
});

app.post("/api/v1/appointments/:id/cancel", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    "UPDATE appointments SET status = 'CANCELLED' WHERE id = $1 AND household_id = $2 RETURNING *",
    [Number(c.req.param("id")), auth.householdId]
  );
  if (res.rows.length === 0) return c.json({ error: "Appointment not found." }, 404);
  return c.json(toAppointmentDto(res.rows[0]));
});

app.post("/api/v1/appointments/:id/complete", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    "UPDATE appointments SET status = 'COMPLETED' WHERE id = $1 AND household_id = $2 RETURNING *",
    [Number(c.req.param("id")), auth.householdId]
  );
  if (res.rows.length === 0) return c.json({ error: "Appointment not found." }, 404);
  return c.json(toAppointmentDto(res.rows[0]));
});

app.delete("/api/v1/appointments/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await pool.query("DELETE FROM appointments WHERE id = $1 AND household_id = $2", [
    Number(c.req.param("id")),
    auth.householdId,
  ]);
  return c.json({ deleted: true });
});

// Vitals
function toVitalDto(r: any) {
  return {
    id: String(r.id),
    type: r.type,
    value1: r.value_1,
    value2: r.value_2,
    unit: r.unit,
    status: r.status || "NORMAL",
    recordedAt: new Date(r.recorded_at).toISOString(),
    familyMemberId: r.family_member_id ? String(r.family_member_id) : null,
    memberName: r.member_name || "Self / Family",
  };
}

app.get("/api/v1/vitals", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    `SELECT vr.*, fm.full_name AS member_name
     FROM vital_readings vr
     LEFT JOIN family_members fm ON fm.id = vr.family_member_id
     WHERE vr.household_id = $1
     ORDER BY vr.recorded_at DESC
     LIMIT 150`,
    [auth.householdId]
  );
  return c.json({ items: res.rows.map(toVitalDto) });
});

app.post("/api/v1/vitals", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const b = await c.req.json().catch(() => ({}));
  const res = await pool.query(
    `INSERT INTO vital_readings (type, value_1, value_2, unit, status, recorded_at, family_member_id, user_id, household_id)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING *`,
    [
      b.type || "BLOOD_PRESSURE",
      Number(b.value1 ?? b.bloodPressureSys ?? 120),
      b.value2 ?? b.bloodPressureDia ?? null,
      b.unit || "mmHg",
      b.status || "NORMAL",
      b.recordedAt ? new Date(b.recordedAt) : new Date(),
      b.familyMemberId ? Number(b.familyMemberId) : null,
      auth.userId,
      auth.householdId,
    ]
  );
  return c.json(toVitalDto(res.rows[0]), 201);
});

app.post("/api/v1/vitals/batch", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const b = await c.req.json().catch(() => ({}));
  const list = Array.isArray(b.readings) ? b.readings : Array.isArray(b.items) ? b.items : [];
  const inserted = [];
  for (const item of list) {
    const res = await pool.query(
      `INSERT INTO vital_readings (type, value_1, value_2, unit, status, recorded_at, family_member_id, user_id, household_id)
       VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING *`,
      [
        item.type || "HEART_RATE",
        Number(item.value1 ?? 72),
        item.value2 ?? null,
        item.unit || "",
        item.status || "NORMAL",
        item.recordedAt ? new Date(item.recordedAt) : new Date(),
        item.familyMemberId ? Number(item.familyMemberId) : null,
        auth.userId,
        auth.householdId,
      ]
    );
    inserted.push(toVitalDto(res.rows[0]));
  }
  return c.json({ items: inserted }, 201);
});

app.delete("/api/v1/vitals/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await pool.query("DELETE FROM vital_readings WHERE id = $1 AND household_id = $2", [
    Number(c.req.param("id")),
    auth.householdId,
  ]);
  return c.json({ deleted: true });
});

// Emergency Contacts & SOS
app.get("/api/v1/emergency/contacts", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    "SELECT * FROM emergency_contacts WHERE household_id = $1 ORDER BY priority ASC, id ASC",
    [auth.householdId]
  );
  return c.json({
    items: res.rows.map((r) => ({
      id: String(r.id),
      name: r.name,
      phone: r.phone,
      relationship: r.relationship,
      priority: r.priority,
    })),
  });
});

app.post("/api/v1/emergency/contacts", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const b = await c.req.json().catch(() => ({}));
  const res = await pool.query(
    `INSERT INTO emergency_contacts (name, phone, relationship, priority, user_id, household_id, created_at, updated_at)
     VALUES ($1,$2,$3,$4,$5,$6,NOW(),NOW()) RETURNING *`,
    [
      b.name || "Emergency Contact",
      b.phone || "",
      b.relationship || "Family",
      Number(b.priority ?? 1),
      auth.userId,
      auth.householdId,
    ]
  );
  const r = res.rows[0];
  return c.json(
    { id: String(r.id), name: r.name, phone: r.phone, relationship: r.relationship, priority: r.priority },
    201
  );
});

app.put("/api/v1/emergency/contacts/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const id = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));
  const res = await pool.query(
    `UPDATE emergency_contacts
     SET name = COALESCE(NULLIF($1, ''), name),
         phone = COALESCE(NULLIF($2, ''), phone),
         relationship = COALESCE(NULLIF($3, ''), relationship),
         priority = COALESCE($4, priority),
         updated_at = NOW()
     WHERE id = $5 AND household_id = $6
     RETURNING *`,
    [
      String(b.name || "").trim(),
      String(b.phone || "").trim(),
      String(b.relationship || "").trim(),
      b.priority != null ? Number(b.priority) : null,
      id,
      auth.householdId,
    ]
  );
  if (res.rows.length === 0) return c.json({ error: "Contact not found." }, 404);
  const r = res.rows[0];
  return c.json({
    id: String(r.id),
    name: r.name,
    phone: r.phone,
    relationship: r.relationship,
    priority: r.priority,
  });
});

app.delete("/api/v1/emergency/contacts/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await pool.query("DELETE FROM emergency_contacts WHERE id = $1 AND household_id = $2", [
    Number(c.req.param("id")),
    auth.householdId,
  ]);
  return c.json({ deleted: true });
});

app.get("/api/v1/emergency/events", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    "SELECT * FROM emergency_events WHERE household_id = $1 ORDER BY created_at DESC LIMIT 50",
    [auth.householdId]
  );
  return c.json({
    items: res.rows.map((r) => ({
      id: String(r.id),
      latitude: r.latitude,
      longitude: r.longitude,
      accuracy: r.accuracy,
      status: r.status || "ACTIVE",
      clientEventId: r.client_event_id,
      createdAt: new Date(r.created_at).toISOString(),
    })),
  });
});

app.post("/api/v1/emergency/sos", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const b = await c.req.json().catch(() => ({}));
  const clientEventId = b.clientEventId || crypto.randomUUID();

  const existing = await pool.query(
    "SELECT id, status, created_at FROM emergency_events WHERE user_id = $1 AND client_event_id = $2 LIMIT 1",
    [auth.userId, clientEventId]
  );
  if (existing.rows.length > 0) {
    const r = existing.rows[0];
    return c.json({ id: String(r.id), status: r.status, createdAt: r.created_at }, 200);
  }

  const res = await pool.query(
    `INSERT INTO emergency_events (latitude, longitude, accuracy, status, user_id, household_id, client_event_id, created_at)
     VALUES ($1,$2,$3,'ACTIVE',$4,$5,$6,NOW())
     RETURNING id, status, created_at`,
    [
      b.latitude != null ? Number(b.latitude) : null,
      b.longitude != null ? Number(b.longitude) : null,
      b.accuracy != null ? Number(b.accuracy) : null,
      auth.userId,
      auth.householdId,
      clientEventId,
    ]
  );
  const r = res.rows[0];
  return c.json({ id: String(r.id), status: r.status, createdAt: r.created_at }, 201);
});

app.post("/api/v1/emergency/events/:id/cancel", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    "UPDATE emergency_events SET status = 'CANCELLED' WHERE id = $1 AND household_id = $2 RETURNING id, status",
    [Number(c.req.param("id")), auth.householdId]
  );
  if (res.rows.length === 0) return c.json({ error: "Event not found." }, 404);
  return c.json({ id: String(res.rows[0].id), status: res.rows[0].status });
});

// Health Records & File Storage
function formatBytesHelper(bytes: number | null | undefined): string {
  const b = Number(bytes || 0);
  if (b <= 0) return "--";
  const units = ["B", "KB", "MB", "GB"];
  let val = b;
  let i = 0;
  while (val >= 1024 && i < units.length - 1) {
    val /= 1024;
    i++;
  }
  return `${val.toFixed(i === 0 ? 0 : 1)} ${units[i]}`;
}

async function ensureHealthRecordFilesTable() {
  await pool.query(`
    CREATE TABLE IF NOT EXISTS health_record_files (
      record_id BIGINT PRIMARY KEY REFERENCES health_records(id) ON DELETE CASCADE,
      content_type VARCHAR(255),
      file_name VARCHAR(255),
      data BYTEA NOT NULL,
      created_at TIMESTAMP NOT NULL DEFAULT NOW()
    )
  `);
}

function toRecordDto(r: any) {
  return {
    id: String(r.id),
    title: r.title,
    type: r.type,
    recordDate: r.record_date
      ? new Date(r.record_date).toISOString().substring(0, 10)
      : new Date().toISOString().substring(0, 10),
    notes: r.notes || "",
    facility: r.facility || "",
    memberName: r.member_name || "Self / Family",
    familyMemberId: r.family_member_id ? String(r.family_member_id) : null,
    hasFile: Boolean(r.stored_name || r.file_name || r.has_blob),
    fileName: r.file_name || null,
    contentType: r.content_type || null,
    sizeBytes: r.size_bytes != null ? Number(r.size_bytes) : 0,
    fileSizeFormatted: formatBytesHelper(r.size_bytes),
  };
}

app.get("/api/v1/records", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureHealthRecordFilesTable();
  const res = await pool.query(
    `SELECT hr.*, fm.full_name AS member_name, (hrf.record_id IS NOT NULL) AS has_blob
     FROM health_records hr
     LEFT JOIN family_members fm ON fm.id = hr.family_member_id
     LEFT JOIN health_record_files hrf ON hrf.record_id = hr.id
     WHERE hr.household_id = $1
     ORDER BY hr.record_date DESC, hr.id DESC`,
    [auth.householdId]
  );
  const items = res.rows.map(toRecordDto);
  return c.json({
    items,
    page: 0,
    totalPages: 1,
    totalElements: items.length,
  });
});

app.post("/api/v1/records", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureHealthRecordFilesTable();

  const contentTypeHeader = c.req.header("content-type") || "";
  let title = "";
  let type = "OTHER";
  let recordDate = new Date().toISOString().substring(0, 10);
  let notes = "";
  let facility = "";
  let familyMemberId: number | null = null;
  let fileBuffer: Buffer | null = null;
  let fileName: string | null = null;
  let fileContentType: string | null = null;

  if (contentTypeHeader.includes("multipart/form-data")) {
    const form = await c.req.parseBody();
    title = String(form.title || "").trim();
    type = String(form.type || "OTHER").trim().toUpperCase();
    recordDate = String(form.recordDate || recordDate).trim().substring(0, 10);
    notes = String(form.notes || "").trim();
    facility = String(form.facility || "").trim();
    if (form.familyMemberId) {
      const parsed = Number(form.familyMemberId);
      if (Number.isFinite(parsed) && parsed > 0) familyMemberId = parsed;
    }
    const uploaded = form.file;
    if (uploaded && typeof uploaded === "object" && "arrayBuffer" in uploaded) {
      const f = uploaded as File;
      const ab = await f.arrayBuffer();
      fileBuffer = Buffer.from(ab);
      fileName = f.name || "document";
      fileContentType = f.type || "application/octet-stream";
    }
  } else {
    const b = await c.req.json().catch(() => ({}));
    title = String(b.title || "").trim();
    type = String(b.type || "OTHER").trim().toUpperCase();
    recordDate = String(b.recordDate || recordDate).trim().substring(0, 10);
    notes = String(b.notes || "").trim();
    facility = String(b.facility || "").trim();
    if (b.familyMemberId) {
      const parsed = Number(b.familyMemberId);
      if (Number.isFinite(parsed) && parsed > 0) familyMemberId = parsed;
    }
  }

  if (!title) {
    title = fileName || "Medical Record";
  }

  const sizeBytes = fileBuffer ? fileBuffer.length : 0;
  const storedName = fileBuffer ? `${crypto.randomUUID()}_${fileName || "file"}` : null;

  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const ins = await client.query(
      `INSERT INTO health_records (
        title, type, record_date, notes, facility,
        file_name, content_type, size_bytes, stored_name,
        family_member_id, user_id, household_id, created_at
      ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,NOW())
      RETURNING *`,
      [
        title,
        type,
        recordDate,
        notes || null,
        facility || null,
        fileName,
        fileContentType,
        sizeBytes,
        storedName,
        familyMemberId,
        auth.userId,
        auth.householdId,
      ]
    );
    const created = ins.rows[0];
    if (fileBuffer && fileBuffer.length > 0) {
      await client.query(
        `INSERT INTO health_record_files (record_id, content_type, file_name, data, created_at)
         VALUES ($1, $2, $3, $4, NOW())`,
        [created.id, fileContentType, fileName, fileBuffer]
      );
    }
    await client.query("COMMIT");

    let memberName = "Self / Family";
    if (familyMemberId) {
      const fmRes = await pool.query(
        "SELECT full_name FROM family_members WHERE id = $1 AND household_id = $2",
        [familyMemberId, auth.householdId]
      );
      if (fmRes.rows[0]?.full_name) memberName = fmRes.rows[0].full_name;
    }

    return c.json(
      toRecordDto({ ...created, member_name: memberName, has_blob: Boolean(fileBuffer) }),
      201
    );
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  } finally {
    client.release();
  }
});

app.get("/api/v1/records/:id/file", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await ensureHealthRecordFilesTable();
  const id = Number(c.req.param("id"));
  const res = await pool.query(
    `SELECT hrf.data, hrf.content_type, hrf.file_name
     FROM health_record_files hrf
     JOIN health_records hr ON hr.id = hrf.record_id
     WHERE hrf.record_id = $1 AND hr.household_id = $2`,
    [id, auth.householdId]
  );
  if (res.rows.length === 0) {
    return c.json({ error: "File not found." }, 404);
  }
  const row = res.rows[0];
  return new Response(row.data, {
    status: 200,
    headers: {
      "Content-Type": row.content_type || "application/octet-stream",
      "Content-Disposition": `inline; filename="${row.file_name || "record"}"`,
    },
  });
});

app.put("/api/v1/records/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const id = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));
  const res = await pool.query(
    `UPDATE health_records
     SET title = COALESCE(NULLIF($1, ''), title),
         type = COALESCE(NULLIF($2, ''), type),
         record_date = COALESCE($3::date, record_date),
         notes = COALESCE($4, notes)
     WHERE id = $5 AND household_id = $6
     RETURNING *`,
    [
      String(b.title || "").trim(),
      String(b.type || "").trim().toUpperCase(),
      b.recordDate ? String(b.recordDate).trim().substring(0, 10) : null,
      b.notes !== undefined ? String(b.notes) : null,
      id,
      auth.householdId,
    ]
  );
  if (res.rows.length === 0) return c.json({ error: "Record not found." }, 404);
  return c.json(toRecordDto(res.rows[0]));
});

app.delete("/api/v1/records/:id", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await pool.query("DELETE FROM health_records WHERE id = $1 AND household_id = $2", [
    Number(c.req.param("id")),
    auth.householdId,
  ]);
  return c.json({ deleted: true });
});

// Activity Logs
app.get("/api/v1/activities", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    "SELECT * FROM activity_logs WHERE household_id = $1 ORDER BY occurred_at DESC, id DESC LIMIT 50",
    [auth.householdId]
  );
  return c.json({
    items: res.rows.map((r) => ({
      id: String(r.id),
      title: r.title,
      subtitle: r.description || "",
      type: r.type,
      timestamp: new Date(r.occurred_at).toISOString(),
    })),
  });
});

app.post("/api/v1/activities", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const b = await c.req.json().catch(() => ({}));
  const res = await pool.query(
    `INSERT INTO activity_logs (title, description, type, occurred_at, user_id, household_id, created_at)
     VALUES ($1,$2,$3,NOW(),$4,$5,NOW()) RETURNING *`,
    [
      b.title || "Activity",
      b.description || b.subtitle || "",
      b.type || "MEDICINE",
      auth.userId,
      auth.householdId,
    ]
  );
  const r = res.rows[0];
  return c.json(
    {
      id: String(r.id),
      title: r.title,
      subtitle: r.description || "",
      type: r.type,
      timestamp: new Date(r.occurred_at).toISOString(),
    },
    201
  );
});

// Notifications
app.get("/api/v1/notifications", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    `SELECT * FROM household_notifications
     WHERE household_id = $1 AND recipient_user_id = $2
     ORDER BY created_at DESC LIMIT 50`,
    [auth.householdId, auth.userId]
  );
  return c.json({
    items: res.rows.map((r) => ({
      id: String(r.id),
      message: r.message,
      type: r.notification_type,
      readAt: r.read_at ? new Date(r.read_at).toISOString() : null,
      createdAt: new Date(r.created_at).toISOString(),
    })),
  });
});

app.post("/api/v1/notifications/:id/read", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await pool.query(
    "UPDATE household_notifications SET read_at = NOW() WHERE id = $1 AND recipient_user_id = $2",
    [Number(c.req.param("id")), auth.userId]
  );
  return c.json({ read: true });
});

app.post("/api/v1/notifications/read-all", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  await pool.query(
    "UPDATE household_notifications SET read_at = NOW() WHERE household_id = $1 AND recipient_user_id = $2 AND read_at IS NULL",
    [auth.householdId, auth.userId]
  );
  return c.json({ ok: true });
});

// Family Chat
app.get("/api/v1/chat/messages", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    `SELECT cm.*, u.full_name AS sender_name, u.role AS sender_role
     FROM chat_messages cm
     JOIN users u ON u.id = cm.sender_id
     WHERE cm.household_id = $1
     ORDER BY cm.created_at ASC, cm.id ASC
     LIMIT 100`,
    [auth.householdId]
  );
  return c.json({
    messages: res.rows.map((r) => ({
      id: String(r.id),
      body: r.body,
      senderName: r.sender_name || "Family Member",
      senderRole: r.sender_role || "FAMILY_MEMBER",
      ownMessage: Number(r.sender_id) === auth.userId,
      createdAt: new Date(r.created_at).toISOString(),
    })),
  });
});

app.post("/api/v1/chat/messages", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const b = await c.req.json().catch(() => ({}));
  const body = String(b.body || "").trim();
  if (!body) return c.json({ error: "Message body is required." }, 400);

  const ins = await pool.query(
    `INSERT INTO chat_messages (body, household_id, sender_id, created_at)
     VALUES ($1, $2, $3, NOW()) RETURNING *`,
    [body, auth.householdId, auth.userId]
  );
  const uRes = await pool.query("SELECT full_name, role FROM users WHERE id = $1", [auth.userId]);
  const r = ins.rows[0];
  return c.json(
    {
      id: String(r.id),
      body: r.body,
      senderName: uRes.rows[0]?.full_name || "Family Member",
      senderRole: uRes.rows[0]?.role || "FAMILY_MEMBER",
      ownMessage: true,
      createdAt: new Date(r.created_at).toISOString(),
    },
    201
  );
});

// Support Tickets
app.get("/api/v1/support/tickets", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const ticketsRes = await pool.query(
    "SELECT * FROM support_tickets WHERE user_id = $1 ORDER BY created_at DESC",
    [auth.userId]
  );
  const items = [];
  for (const t of ticketsRes.rows) {
    const msgsRes = await pool.query(
      "SELECT * FROM support_ticket_messages WHERE ticket_id = $1 ORDER BY created_at ASC",
      [t.id]
    );
    items.push({
      id: String(t.id),
      subject: t.subject,
      category: t.category || "GENERAL",
      priority: t.priority || "MEDIUM",
      status: t.status || "OPEN",
      createdAt: new Date(t.created_at).toISOString(),
      messages: msgsRes.rows.map((m) => ({
        id: String(m.id),
        body: m.body,
        authorType: m.author_type,
        createdAt: new Date(m.created_at).toISOString(),
      })),
    });
  }
  return c.json({ items });
});

app.post("/api/v1/support/tickets", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const b = await c.req.json().catch(() => ({}));
  const subject = String(b.subject || "").trim() || "Support Request";
  const bodyText = String(b.description || b.body || subject).trim();
  const category = String(b.category || "GENERAL").trim().toUpperCase();
  const priority = String(b.priority || "MEDIUM").trim().toUpperCase();

  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const tIns = await client.query(
      `INSERT INTO support_tickets (subject, category, priority, status, user_id, reopen_count, created_at)
       VALUES ($1,$2,$3,'OPEN',$4,0,NOW()) RETURNING *`,
      [subject, category, priority, auth.userId]
    );
    const t = tIns.rows[0];
    const mIns = await client.query(
      `INSERT INTO support_ticket_messages (ticket_id, author_type, author_user_id, body, created_at)
       VALUES ($1,'USER',$2,$3,NOW()) RETURNING *`,
      [t.id, auth.userId, bodyText]
    );
    await client.query("COMMIT");
    return c.json(
      {
        id: String(t.id),
        subject: t.subject,
        category: t.category,
        priority: t.priority,
        status: t.status,
        createdAt: new Date(t.created_at).toISOString(),
        messages: [
          {
            id: String(mIns.rows[0].id),
            body: mIns.rows[0].body,
            authorType: "USER",
            createdAt: new Date(mIns.rows[0].created_at).toISOString(),
          },
        ],
      },
      201
    );
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  } finally {
    client.release();
  }
});

app.post("/api/v1/support/tickets/:id/reply", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const ticketId = Number(c.req.param("id"));
  const b = await c.req.json().catch(() => ({}));
  const bodyText = String(b.body || b.message || "").trim();
  if (!bodyText) return c.json({ error: "Reply body is required." }, 400);

  const mIns = await pool.query(
    `INSERT INTO support_ticket_messages (ticket_id, author_type, author_user_id, body, created_at)
     VALUES ($1,'USER',$2,$3,NOW()) RETURNING *`,
    [ticketId, auth.userId, bodyText]
  );
  return c.json({ id: String(mIns.rows[0].id), body: mIns.rows[0].body }, 201);
});

app.post("/api/v1/support/tickets/:id/reopen", async (c) => {
  const auth = c.get("auth" as never) as AuthContext;
  const res = await pool.query(
    "UPDATE support_tickets SET status = 'OPEN', reopen_count = reopen_count + 1 WHERE id = $1 AND user_id = $2 RETURNING *",
    [Number(c.req.param("id")), auth.userId]
  );
  if (res.rows.length === 0) return c.json({ error: "Ticket not found." }, 404);
  return c.json({ id: String(res.rows[0].id), status: res.rows[0].status });
});

export default app;
