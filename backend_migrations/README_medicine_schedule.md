# Medicine Schedule & Dose Logs Backend Contract

## New `medicines` Fields (camelCase JSON)
- `frequencyType`: `'DAILY' | 'WEEKLY' | 'MONTHLY' | 'CUSTOM'` (default `'DAILY'`)
- `startDate`: `'yyyy-MM-dd'` (nullable)
- `endDate`: `'yyyy-MM-dd'` (nullable)
- `durationDays`: `int` (nullable, `null` = ongoing)
- `weekDays`: `int[]` (`1` = Monday ... `7` = Sunday)
- `monthDay`: `int` (`1`–`31`, nullable)
- `customIntervalDays`: `int` (nullable)
- `customDates`: `string[]` (`yyyy-MM-dd`, nullable)

## Endpoints
- `POST /api/v1/medicines/{id}/dose-logs`
  - Request body: `{ "scheduledAt": "ISO-8601", "action": "COMPLETED | SNOOZED | MISSED", "snoozeCount": 0 }`
  - Response `201`: `{ "id", "medicineId", "scheduledAt", "action", "actionAt", "snoozeCount" }`
- `GET /api/v1/medicines/{id}/dose-logs`
  - Response `200`: `{ "items": [ ... ] }`
