# Changelog

## 1.1.0 (unreleased)

The stream takes the same filters as search. Only the renamed stream filters break; everything else is additive.

Contract kit: 3.1.0-rc.2.

### Breaking

- `stream` and `raw_stream`: `language` (one string) is now `languages` (a list, `["en"]` by default on the server, several languages are delivered live).
- `stream` only: `exclude_empty_content` is now `has_content`. `raw_stream` never had `exclude_empty_content` and takes no `has_content` (raw is delivered before tagging).
- Why a minor release: since the server update for this release, the v3 stream rejects the old names with `VALIDATION_FAILED` (no aliases), so code with the old names fails at runtime on any SDK version. The SDK now raises `Finlight::ValidationError` for them before the dial, with the issue `renamed to languages` or `renamed to has_content`.

### Added

- One filter set for `articles.search`, `stream` and `raw_stream`: `Finlight::ARTICLE_FILTER_KEYS` (the 19 filters) and `Finlight::RAW_FILTER_KEYS` (the 6 raw filters). `stream` now takes `languages`, `has_content`, `roles`, `min_relevance`, `sectors`, `company_countries`, `exchanges`, `event_types`, `event_directions` and `min_importance`; `raw_stream` takes `languages`.
- `client_nonce:` on `stream` and `raw_stream`. When set, exactly this value is sent on every connection of the stream (also after a reconnect or a rotation). Without it the SDK makes one per connection, as before.
- Frame metadata on `StreamEvent`: `event_id`, `occurred_at`, `payload_version` and `changed_fields` (each `nil` when the frame has none). They are readers next to the members, so `members`, `to_h` and `==` of a `StreamEvent` do not change.
- `Finlight::DEDUPE_CACHE_SIZE` (10000), the most `eventId` values a stream remembers.
- Unknown keywords raise `Finlight::ValidationError` (still an `ArgumentError`) with `param` set to the key and the issue text of the contract, for example `stream parameter "limit": not available on a stream`, `raw_stream parameter "roles": not available on raw: raw is delivered before tagging`, `articles.search parameter "extended": use include with payloadVersion 3`. Before, the message was `<method> does not take "<key>"`.
- A `payload_version` you set on `stream` or `raw_stream` is refused locally with the issue `set by the SDK; leave it out` (the SDK sends `payloadVersion` 3 itself).

### Changed

- Duplicates are dropped by `eventId` (contract 3.3), one cache per stream. It survives reconnects and rotations and is never shared between streams. A frame without `eventId` is delivered without dedupe. Before, the key was the event name, the article id and a hash of the data.
- `dedupe_cache_size` defaults to 10000 (was 1000). A larger value is capped to 10000 with one warning when the config is built. `0` turns dedupe off (it was rejected before).
- `raw_stream(include: nil)` is accepted and means not set, like every `nil` (it raised before). Any other `include` on a raw stream still raises, now with the values named.
- `languages: []` and `min_relevance` outside 0 to 1 are checked locally on streams too, as on search.
- `errors[].issue`: when a detail has no `issue`, its constraint texts are joined with `, ` (they were joined with `; `).

## 1.0.0 (2026-11-29)

**Breaking release.** 1.0.0 speaks only the finlight API v3 (REST `/v3`, WebSocket `payloadVersion` 3,
v3 webhooks). Code written for 0.x does not run unchanged. To stay on 0.x, pin
`gem "finlight-client", "~> 0.1.0"`. Migration guide: <https://docs.finlight.me/migration/v2-to-v3>

Contract kit: 3.0.0-rc.6.

### Removed

- `company_cache_size` (config) and the SDK's own cache of company records, removed in contract 3.0.0-rc.6.
  The SDK does not cache: `companies.get` sends `If-None-Match` only with your `if_none_match`, and a 304
  returns `nil`, never a stored record. Passing `company_cache_size` raises `Finlight::ValidationError`
  (unknown config key). To save credits keep the records yourself (ETag and Cache-Control are in
  `cache_info`) and do not call again within `max-age`; a 304 also costs 1 credit.
- Everything from API v1 and v2: `Finlight::Client#websocket` and `#raw_websocket`, `ArticleService`,
  `SourceService`, `WebhookService`, `ApiClient`, the v2 models and params, `FlexTime`, `BlockedError`,
  `Finlight::Client::VERSION` and `CLIENT_VERSION`.
- The entry point `require "finlight/client"`; use `require "finlight"`. `require "finlight/client"` now
  raises a `LoadError` that says so and links the migration guide.

### Added

- `Finlight::Client` with `articles.search`, `articles.search_all`, `articles.get`, `articles.get_by_link`,
  `companies.search`, `companies.get_many`, `companies.get` (with `if_none_match` and `cache_info`) and
  `sources.list`. Parameters are explicit keyword arguments; unknown keys and wrong shapes raise
  `Finlight::ValidationError` before any request. Only the keys you pass are sent.
- Company and source lookups cost 1 credit per request (`get_many` 1 per request, not per id), like
  article requests. A 304 and errors cost 1 credit too. A 429 is possible on lookups too.
- `search_all` freezes the request body and changes only the cursor; it stops after `max_pages` (default 10),
  logs a warning and keeps `next_cursor`. It can be iterated once.
- Immutable `Data` models (`Article`, `Company`, `CompanyRecord`, `Source`, ...) that ignore unknown keys,
  keep the raw JSON (`raw_json`, `to_wire`) and tell absent from null (`content_present?`,
  `sentiment_present?`, `companies_present?`, `events_present?`). Timestamps stay Strings, with strict
  `*_time` readers. Broken list entries are skipped, logged and kept in `skipped`.
- `articles.search`, `articles.search_all`, `client.stream` and `client.raw_stream` take `source_types` and
  `exclude_source_types` (`sourceTypes`, `excludeSourceTypes`), lists of `Finlight::SourceType` values. They
  are sent only when set. A server older than the release ignores them on the streams, so the filter has no
  effect there. Webhooks take the same filters in the dashboard.
- Open vocabularies as String constants (`Finlight::EventType`, `Finlight::CompanyRole`,
  `Finlight::SourceType`, ...). `Finlight::SourceType` has 7 values: `newswire`, `press_release`,
  `financial_media`, `general_media`, `aggregator`, `blog`, `government`. `source.type` and `Source#type` are
  `nil` when the source is not classified.
- `client.stream(...)` and `client.raw_stream(...)`: a blocking `each` with ping and pong watchdog, rotation
  before the 2 hour limit, the same subscribe after every reconnect, a duplicate filter, hooks
  `on_admitted`, `on_reconnect`, `on_error` and `on_quota_wait`, and typed terminal errors
  (`PreemptedError`, `ApiError`). When the monthly WebSocket quota is used up (dial 403 "quota exceeded" or
  `connection.preempted` with reason `quota_exceeded`) the stream tries again every hour until the quota
  allows it, logging a warning and calling `on_quota_wait` each time. On by default; `quota_reconnect: false`
  ends the stream with the error instead; `quota_reconnect_interval` sets the interval. A preempt with
  reason `connection_limit` stays terminal. A refused or failed rotation dial (a plan at its connection
  limit) closes the old connection, waits for its close reply (at most 5 s) and dials again at once,
  without `on_error`; only a refusal of that dial waits as usual. The reconnect backoff starts over only
  after a pong or an article, not on `connection.admitted`.
- The WebSocket dial sends `x-api-key` in lowercase and reads the body of a refused upgrade.
- `Finlight::Webhooks.construct_event`, `construct_event_from_values` and `verify_signature`. A correctly
  signed body that is not `payloadVersion` 3 returns `Finlight::WrongPayloadVersion` (answer it with 2xx).
- Errors: `Finlight::ApiError` with one subclass per problem code, `ValidationError` (an `ArgumentError`),
  `NetworkError`, `TimeoutError`, `DecodeError`, `WebhookVerificationError`, `PreemptedError`. Every error
  includes `Finlight::Error` and has a `kind` String.
- Retries: up to 3 for 5xx, network errors and timeouts; never for 400, 401, 403, 404 and a monthly 429,
  which fails at once on REST, also inside `search_all`. A burst 429 waits `Retry-After` (10 s without it)
  and retries once; on by default, `retry_on_burst: "off"` turns it off.
- `User-Agent: finlight-client-ruby/1.0.0` and `x-client-version: 1.0.0` on every request and dial.
- Conformance suite: the shared API v3 contract kit runs in RSpec, one example per case (`CONFORMANCE.md`).

### Requirements

- Ruby 3.2+, `websocket-driver` >= 0.7.7 (< 1.0), `logger` >= 1.5.

## 0.1.0

Initial release (API v2).
