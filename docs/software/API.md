# HTTP API v1

Use /docs and /openapi.json locally for executable schemas. Production disables interactive documentation and schema routes. Send UTF-8 JSON and Authorization: Bearer TOKEN after registration or login. Dev base is http://127.0.0.1:8000. Production requires HTTPS. Railway's internal GET /ready probe is the only HTTP exception. No raw audio or arbitrary metadata is accepted.

|Operation|Input and result|
|---|---|
|GET /health, /ready|Liveness and database schema readiness|
|POST /register|email, password (10–128 characters), consent true, source sim, test or watch. Returns 201 with id, email, source and token. Watch registration is disabled by default. The test source is reserved for synthetic BLE data.|
|POST /login, /logout|Login with email and password to receive a seven-day token. Logout revokes the presented token.|
|GET /me|Account, last_sync timestamp and min_quality|
|POST /devices, GET /devices|Register id and label, or list owned devices. Repeating the same registration is safe. The test_ prefix is exclusive to test accounts. Watch registration and sync require an explicit WATCH_OWNERS device-to-account mapping.|
|POST /devices/{id}/sync|Object containing packets array of 1–100 v1 packets. Returns ack ID list, added count and ts. Atomic.|
|GET /measurements|Newest first. Optional device, inclusive start, exclusive end, offset and limit (1–1000).|
|GET /history|Required start and end in UTC midnight epoch seconds, end exclusive. Up to 3660 days. Returns metrics, points, width in seconds, good and total counts, expected bins and daily health/sleep breakdowns.|
|GET /reports/{period}?anchor=2025-01-01|daily, monthly or yearly calendar PDF for the signed-in account|
|DELETE /data, DELETE /me|Erase data or erase account respectively|

Example sync body for a simulator account

```json
{"packets":[{"v":1,"id":"0000000000000001","ts":1735689600,"source":"sim","quality":0.95,"hr":65,"movement":0}]}
```

See [BLE fields](BLE_PROTOCOL.md). A missing value is omitted or null. 401 requires authentication, 403 indicates consent/source restrictions, 404 conceals unavailable devices, 409 indicates an identity collision, 422 indicates a contract error and 503 signals storage failure. Retry temporary failures unchanged. Investigate permanent conflicts before resuming a blocked queue. Never relabel a simulated packet to bypass rejection.

