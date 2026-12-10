# Member App Access, Activation & FCM Sync Backend Contract

## Member Access Fields (`FamilyMemberDto`)
- `email`: `string?`
- `phone`: `string?` (E.164 normalized)
- `linkedUserId`: `string?`
- `accessStatus`: `'NONE' | 'INVITED' | 'ACTIVE'`
- `inviteCode`: `string?` (returned **once** to `FAMILY_ADMIN` on invite creation/resend)

## Endpoints
- `POST /api/v1/family-members` / `PUT /api/v1/family-members/{id}`: accepts `email`, `phone`, `giveAccess` (`FAMILY_ADMIN` only).
- `POST /api/v1/family-members/{id}/invite/resend`: regenerates 6-digit code (`FAMILY_ADMIN` only).
- `DELETE /api/v1/family-members/{id}/access`: revokes app access (`FAMILY_ADMIN` only).
- `POST /api/auth/login`: accepts `{ "identifier": "<email or E.164 phone>", "password": "..." }` (and `"email"` for backward compatibility). Returns `403 ACCOUNT_NOT_ACTIVATED` if `status == 'INVITED'`.
- `POST /api/auth/invite/start`: `{ "identifier": "..." }` → sends OTP by email if present, or instructs user to enter the 6-digit admin invite code.
- `POST /api/auth/invite/verify`: `{ "identifier": "...", "code": "123456" }` → enforces max 5 attempts & 72h expiry.
- `POST /api/auth/invite/complete`: `{ "identifier": "...", "code": "123456", "password": "..." }` → activates user & returns JWT session tokens.
- `GET /api/v1/me`: includes `familyMemberId` and `householdId`.
- `POST /api/v1/devices`: `{ "token": "...", "platform": "android|ios" }`.
- `DELETE /api/v1/devices/{token}`: unregisters device token on logout.

## Authorization & FCM Payloads
- `FAMILY_MEMBER` may only `GET /api/v1/medicines` for their `linkedMemberId` and `POST /take` or `/dose-logs` for their own medicines (`403` on other members or create/update/delete).
- FCM data messages: `{"type": "medicines_changed"}` on medicine CUD; `{"type": "dose_logged"}` on dose completion/snooze.
